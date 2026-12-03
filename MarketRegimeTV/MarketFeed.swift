import SwiftUI
import Foundation

enum ConnectionState: Equatable {
    case demo, connecting, receiving, retrying(String), paused
    var label: String {
        switch self {
        case .demo: return "Demo data"
        case .connecting: return "Connecting"
        case .receiving: return "Connected"
        case .retrying: return "Reconnecting"
        case .paused: return "Paused"
        }
    }
    var holdsOldValues: Bool { self != .receiving && self != .demo }
}

@MainActor
final class MarketFeed: ObservableObject {
    static let preference = "marketServerURL"
    @Published private(set) var address: String
    @Published private(set) var revision = 0
    @Published private(set) var state: ConnectionState
    @Published private(set) var snapshot: MarketSnapshot?
    private(set) var vixChart: VIXSessionChart?
    private var vixCoverageStart: Date?
    private var lastVIXTick: Date?
    private var lastSavedChart: VIXSessionChart?
    private var lastCacheMinute: Int?
    private static let chartCache = URL.cachesDirectory.appending(path: "market-regime-vix.json")
    private var closingPrices: ClosingPrices?
    private(set) var breadthDay: BreadthDay?
    private(set) var priorBreadthDay: BreadthDay?
    private var archiveRevision: Int64?
    private static let breadthFile = URL.cachesDirectory.appending(path: "market-regime-breadth.json")
    private var breadthDirty = false
    private var breadthSaveMinute: Int?
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: "benchmarkClosingPrices") {
            closingPrices = try? JSONDecoder().decode(ClosingPrices.self, from: data)
        }
        let saved = defaults.string(forKey: Self.preference) ?? ""
        address = saved
        state = saved.isEmpty ? .demo : .connecting
        if address.isEmpty {
            snapshot = Demo.snapshot
            vixChart = Demo.snapshot.vixChart
            breadthDay = Demo.breadthDay
        } else {
            restoreBreadth()
            restoreVIXCache()
        }
    }

    private func updateClosingPrices(_ frame: inout MarketSnapshot) {
        guard frame.showsRegularClose, let end = frame.session?.last_close else { return }
        var cache = ClosingPrices(address: address, end: end, prices: [:])
        if let saved = closingPrices, saved.address == address, saved.end == end { cache = saved }
        for quote in frame.equities.prefix(4) {
            if let price = frame.reportedClose(for: quote, at: end) {
                // Algebraically equivalent phase returns can differ below a microdollar.
                cache.prices[quote.symbol] = (price * 1_000_000).rounded() / 1_000_000
            }
        }
        frame.cachedCloses = cache
        if cache != closingPrices, !cache.prices.isEmpty, let data = try? JSONEncoder().encode(cache) {
            defaults.set(data, forKey: "benchmarkClosingPrices")
            closingPrices = cache
        }
    }

    private func restoreBreadth() {
        breadthDay = nil
        priorBreadthDay = nil
        archiveRevision = nil
        breadthDirty = false
        breadthSaveMinute = nil
        if let data = try? Data(contentsOf: Self.breadthFile),
           let cache = try? JSONDecoder().decode(BreadthCache.self, from: data), cache.address == address {
            breadthDay = cache.day
            priorBreadthDay = cache.previous
        }
    }

    private func saveBreadth() {
        guard breadthDirty, !address.isEmpty, let day = breadthDay else { return }
        do {
            let data = try JSONEncoder().encode(BreadthCache(address: address, day: day, previous: priorBreadthDay))
            try data.write(to: Self.breadthFile, options: .atomic)
            breadthDirty = false
        } catch { /* Retry on the next minute or when the app leaves the foreground. */ }
    }

    private func updateBreadth(_ frame: MarketSnapshot) {
        let bounds = frame.breadthSessionBounds
        if let bounds, breadthDay?.start != bounds.start || breadthDay?.end != bounds.end {
            if let old = breadthDay, old.end < bounds.start { priorBreadthDay = old }
            else { priorBreadthDay = nil }
            breadthDay = BreadthDay(start: bounds.start, end: bounds.end)
            breadthDirty = false
            breadthSaveMinute = nil
        }
        guard let dayEnd = breadthDay?.end,
              bounds != nil || (frame.showsRegularClose && frame.session?.last_close == dayEnd),
              let b = frame.overviewBreadth, frame.showsRegularClose || b.state == "current",
              let point = BreadthPoint(b), point.at <= frame.generatedAt else { return }
        if breadthDay?.record(point) == true {
            breadthDay?.universeSize = b.universeSize
            breadthDirty = true
        }
        let minute = Int(frame.generatedAt.timeIntervalSince1970 / 60)
        if breadthDirty && (minute != breadthSaveMinute || frame.showsRegularClose) {
            saveBreadth()
            breadthSaveMinute = minute
        }
    }

    private func fetchArchive(_ url: URL, using session: URLSession, run: Int) async {
        do {
            let endpoint = url.appending(queryItems: [URLQueryItem(name: "history", value: "breadth")])
            let (raw, response) = try await session.data(for: URLRequest(url: endpoint, timeoutInterval: 12))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return }
            let archive = try MarketSnapshot.wireDecoder().decode(BreadthArchiveResponse.self, from: raw)
            guard !Task.isCancelled, run == revision, archive.version == 1,
                  let expected = snapshot?.breadthSessionBounds?.end,
                  let current = archive.sessions.last(where: { $0.close == expected }) else { return }
            breadthDay = current.merged(with: breadthDay)
            if let prev = archive.sessions.last(where: { $0.close < current.open }) {
                priorBreadthDay = prev.merged(with: priorBreadthDay)
            }
            archiveRevision = archive.revision
            breadthDirty = true
            saveBreadth()
            objectWillChange.send()
        } catch { /* Live observations continue; the next request retries. */ }
    }

    private func restoreVIXCache() {
        vixChart = nil
        if let data = try? Data(contentsOf: Self.chartCache),
           let cache = try? JSONDecoder().decode(VIXChartCache.self, from: data), cache.address == address {
            vixChart = cache.chart
            lastSavedChart = cache.chart
        }
    }

    private func updateVIX(_ frame: MarketSnapshot) {
        let q = frame.vix
        if var chart = frame.vixChart {
            chart.current.fillGaps(from: vixChart?.current)
            let prior = vixChart?.current.start == chart.prior?.start ? vixChart?.current : vixChart?.prior
            chart.prior?.fillGaps(from: prior)
            vixChart = chart
        } else {
            // Use the live calendar at the bell, even before the first equity bar is ready.
            let regular = frame.session?.phase == "regular" ? frame.session : nil
            if let start = regular?.start ?? frame.benchmarkChart?.start,
               let end = regular?.end ?? frame.benchmarkChart?.end,
               vixChart?.current.start != start {
                let priorStart = frame.benchmarkChart.flatMap { $0.start == start ? $0.prior?.start : $0.start }
                let prior = vixChart?.current.start == priorStart ? vixChart?.current : nil
                vixChart = VIXSessionChart(current: RegularSessionPrices(start: start, end: end), prior: prior)
            }
            if let at = q?.asOf, let value = q?.value, q?.state == "current", value > 0,
               lastVIXTick.map({at > $0}) ?? true {
                vixChart?.current.record(value, at: at, coveredFrom: vixCoverageStart)
            }
        }
        lastVIXTick = q?.asOf
        let minute = Int(frame.generatedAt.timeIntervalSince1970 / 60)
        guard minute != lastCacheMinute else { return }
        lastCacheMinute = minute
        if let vixChart, vixChart != lastSavedChart,
           let data = try? JSONEncoder().encode(VIXChartCache(address: address, chart: vixChart)) {
            do {
                try data.write(to: Self.chartCache, options: .atomic)
                lastSavedChart = vixChart
            } catch { /* The chart remains available in memory when tvOS evicts caches. */ }
        }
    }

    var suggestedAddress: String {
        address.isEmpty ? defaults.string(forKey: "lastMarketServerURL") ?? "" : address
    }

    func connect(_ input: String) throws {
        let url = try ServerEndpoint(input).http.absoluteString
        if address != url {
            saveBreadth()
            address = url
            restoreBreadth()
            snapshot = nil; vixChart = nil; lastSavedChart = nil; lastCacheMinute = nil
        }
        defaults.set(url, forKey: Self.preference)
        defaults.set(url, forKey: "lastMarketServerURL")
        state = .connecting
        revision += 1
    }

    func demo() {
        saveBreadth()
        defaults.removeObject(forKey: Self.preference)
        address = ""
        state = .demo
        breadthDirty = false
        breadthDay = Demo.breadthDay
        priorBreadthDay = nil
        archiveRevision = nil
        vixChart = Demo.snapshot.vixChart
        snapshot = Demo.snapshot
        revision += 1
    }

    func monitor(active: Bool) async {
        let run = revision
        guard !address.isEmpty else { return }
        guard active else { saveBreadth(); state = .paused; return }
        guard let endpoint = try? ServerEndpoint(address) else {
            state = .retrying(FeedError.address.localizedDescription)
            return
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)
        var historyRequest: Task<Void, Never>?
        var nextHistoryRequest = Date.distantPast
        defer { historyRequest?.cancel(); session.invalidateAndCancel() }
        var delay = 1
        state = .connecting
        while !Task.isCancelled && run == revision {
            vixCoverageStart = nil
            lastVIXTick = nil
            let socket = session.webSocketTask(with: endpoint.socket)
            socket.maximumMessageSize = 4 * 1024 * 1024
            socket.resume()
            do {
                try await withTaskCancellationHandler {
                    while !Task.isCancelled && run == revision {
                        // A healthy server sends one frame each second, even in a closed market.
                        let watchdog = Task {
                            try await Task.sleep(for: .seconds(12))
                            socket.cancel(with: .goingAway, reason: nil)
                        }
                        let frame: URLSessionWebSocketTask.Message
                        do { frame = try await socket.receive() }
                        catch { watchdog.cancel(); throw error }
                        watchdog.cancel()
                        try Task.checkCancellation()
                        guard revision == run else { return }
                        let data: Data
                        switch frame {
                        case .string(let s): data = Data(s.utf8)
                        case .data(let d): data = d
                        @unknown default: throw FeedError.invalidFrame
                        }
                        var fresh = try MarketSnapshot.decode(data)
                        updateClosingPrices(&fresh)
                        if ["ok","partial"].contains(fresh.sources["databento"]?.status ?? "") {
                            if vixCoverageStart == nil { vixCoverageStart = fresh.generatedAt }
                        } else { vixCoverageStart = nil }
                        updateVIX(fresh)
                        updateBreadth(fresh)
                        snapshot = fresh
                        if let version = fresh.historyRevision, version != archiveRevision, Date() >= nextHistoryRequest {
                            nextHistoryRequest = Date().addingTimeInterval(45)
                            historyRequest?.cancel()
                            historyRequest = Task { await fetchArchive(endpoint.http, using: session, run: run) }
                        }
                        if state != .receiving { state = .receiving }
                        delay = 1
                    }
                } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
            } catch {
                guard !Task.isCancelled && run == revision else { return }
                let detail: String
                if let error = error as? FeedError { detail = error.localizedDescription }
                else if error is DecodingError { detail = FeedError.invalidFrame.localizedDescription }
                else { detail = "Check the server address, Wi-Fi or Ethernet, and local network permission." }
                state = .retrying(detail)
            }
            socket.cancel(with: .goingAway, reason: nil)
            guard !Task.isCancelled && run == revision else { return }
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            delay = min(delay * 2, 15)
        }
    }
}
