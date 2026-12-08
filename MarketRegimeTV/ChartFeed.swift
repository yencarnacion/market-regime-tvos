import AVFoundation
import Foundation
import SwiftUI

struct TickerFrame: Decodable {
    let symbol, phase, feed, day: String
    var asOf, anchor, volumeStart: Date
    var lastAt: Date?
    var last, previousClose, regularClose, low, high, rangeLast: Double?
    var volume, minuteVolume: Int?
    let notice: String?
    var points: [Candle]
    let candleSeed: CandleSync.Seed?
    let quote: ChartQuote?
    let prints: [Print]

    struct Candle: Decodable {
        let t: Date
        var o, h, l, c: Double
        var v: Int
        var s9, s20, upper, lower, av: Double?
        let anchor: Int
        var vw: Double? = nil
    }

    struct Print: Decodable {
        let t: Date
        let p: Double
        let s: Int
        let x: String
        let side: Int?
        let basis: String?
        let seq: UInt64?
        var quoteClass: String? = nil
        var priceEligible: Bool? = nil
        var volumeEligible: Bool? = nil
        var atNS: Int64? = nil
        var tradeKey: String? = nil
        var c: [String]? = nil  // SIP sale conditions
        var z: String? = nil    // listing tape
    }

    var change: Double? {
        guard let last, let previousClose, previousClose > 0 else { return nil }
        return 100 * (last / previousClose - 1)
    }
}

struct ChartQuote: Decodable {
    let t: Date
    let bp, ap: Double
    let bs, `as`: Int
    var spread: Double? { bp > 0 && ap >= bp ? ap - bp : nil }
}

@MainActor
final class ChartBook: ObservableObject {
    @Published private(set) var quote: ChartQuote?
    func clear() { quote = nil }
    func accept(_ next: ChartQuote?) {
        guard let next, next.t >= (quote?.t ?? .distantPast) else { return }
        quote = next
    }
}

// A snapshot supplies completed bars and a precise cutoff for its partial
// minute. Keep the executions arriving in flight and replay only its uncovered
// suffix. Incremental packets never require rebuilding chart history.
struct CandleSync {
    struct Seed: Decodable {
        let through, firstPriceNS, lastPriceNS: Int64
        let keys: [String]
        let eligibleVolume: Int
        let eligibleCash, priorAnchorVolume, priorAnchorCash: Double
        let open, close, start4: Date
    }

    private var seed: Seed?
    private var pending = [TickerFrame.Print]()
    private var overlap = [String: Int]()
    private var snapshotNS: Int64 = 0
    private var evictedNS: Int64 = 0
    private var minute: Int64 = 0
    private var first: Int64 = 0
    private var last: Int64 = 0
    private var latestPrint: Int64 = 0
    private var eligibleShares = 0
    private var cash = 0.0, priorCash = 0.0, priorVolume = 0.0
    private static let ns: Int64 = 1_000_000_000
    private static let minuteNS: Int64 = 60_000_000_000

    mutating func reset(to next: TickerFrame, previous: TickerFrame?) -> TickerFrame {
        guard let start = next.candleSeed else {
            if let previous, seed != nil, previous.day == next.day, previous.phase == next.phase,
               previous.feed == next.feed, next.phase != "closed" { return previous }
            self = Self()
            return next
        }
        let boundary = Int64(floor(next.asOf.timeIntervalSince1970 / 60)) * Self.minuteNS
        let cutoff = max(boundary - 1, start.through)
        if let previous, seed != nil, previous.day == next.day && previous.feed == next.feed,
           cutoff < max(snapshotNS, evictedNS) { return previous }

        var result = next
        var bridgeCash = 0.0, bridgeVolume = 0.0
        if let previous, previous.feed == next.feed && previous.day == next.day {
            // A provider minute bar can be published shortly after the rollover.
            for bar in previous.points.suffix(2) where bar.t < Date(timeIntervalSince1970: Double(boundary / Self.ns))
                && bar.t >= next.asOf.addingTimeInterval(-120) && !result.points.contains(where: { $0.t == bar.t }) {
                result.points.append(bar)
                if bar.anchor == Int(next.anchor.timeIntervalSince1970), let vw = bar.vw {
                    bridgeVolume += Double(bar.v); bridgeCash += vw * Double(bar.v)
                }
                if bar.t >= result.volumeStart { result.volume = result.volume.map { $0 + bar.v } }
            }
            result.points.sort { $0.t < $1.t }
            if result.points.count > 120 { result.points.removeFirst(result.points.count - 120) }
        } else { pending.removeAll() }
        seed = start; snapshotNS = cutoff; evictedNS = 0; minute = boundary
        first = start.firstPriceNS; last = start.lastPriceNS; latestPrint = start.through
        eligibleShares = start.eligibleVolume; cash = start.eligibleCash
        priorCash = start.priorAnchorCash + bridgeCash; priorVolume = start.priorAnchorVolume + bridgeVolume
        overlap = start.keys.reduce(into: [:]) { $0[$1, default: 0] += 1 }
        let replay = pending
        pending = []
        apply(replay, to: &result)
        return result
    }

    mutating func apply(_ ticks: [TickerFrame.Print], to frame: inout TickerFrame) {
        guard let seed else { return }
        for tick in ticks {
            guard let ns = tick.atNS, let key = tick.tradeKey, tick.s > 0, tick.p > 0,
                  let priceOK = tick.priceEligible, let volumeOK = tick.volumeEligible, ns >= snapshotNS else { continue }
            if ns == snapshotNS, let remaining = overlap[key], remaining > 0 {
                overlap[key] = remaining - 1
                continue
            }
            let bucket = ns / Self.minuteNS * Self.minuteNS
            guard bucket >= minute else { continue }
            pending.append(tick)
            let time = Date(timeIntervalSince1970: Double(bucket / Self.ns))
            if bucket > minute {
                finishStudies(in: &frame)
                if let bar = frame.points.last, Int64(bar.t.timeIntervalSince1970) == minute / Self.ns, eligibleShares > 0 {
                    priorCash += cash / Double(eligibleShares) * Double(bar.v); priorVolume += Double(bar.v)
                }
                if minute < Int64(seed.start4.timeIntervalSince1970) * Self.ns && time >= seed.start4 {
                    frame.volumeStart = seed.start4; frame.volume = 0
                }
                let anchor = time >= seed.close ? seed.close : time >= seed.open ? seed.open : frame.anchor
                if anchor != frame.anchor { frame.anchor = anchor; priorCash = 0; priorVolume = 0 }
                minute = bucket; frame.minuteVolume = 0; first = 0; last = 0; cash = 0; eligibleShares = 0
            }
            if ns >= latestPrint { frame.last = tick.p; frame.lastAt = tick.t; latestPrint = ns }
            frame.asOf = max(frame.asOf, tick.t)
            if volumeOK {
                frame.minuteVolume = (frame.minuteVolume ?? 0) + tick.s
                frame.volume = frame.volume.map { $0 + tick.s }
            }
            let hasBar = frame.points.last?.t == time
            guard priceOK || hasBar else { continue }
            var bar = hasBar ? frame.points.removeLast() : TickerFrame.Candle(t: time, o: tick.p, h: tick.p, l: tick.p, c: tick.p, v: 0,
                s9: nil, s20: nil, upper: nil, lower: nil, av: nil, anchor: Int(frame.anchor.timeIntervalSince1970))
            if priceOK {
                if first == 0 || ns < first { bar.o = tick.p; first = ns }
                if ns >= last { bar.c = tick.p; last = ns }
                bar.h = max(bar.h, tick.p); bar.l = min(bar.l, tick.p)
                cash += tick.p * Double(tick.s); eligibleShares += tick.s
                if time < seed.close {
                    frame.rangeLast = bar.c; frame.low = min(frame.low ?? bar.l, bar.l); frame.high = max(frame.high ?? bar.h, bar.h)
                }
            }
            bar.v = frame.minuteVolume ?? 0
            if eligibleShares > 0, priorVolume + Double(bar.v) > 0 {
                let vw = cash / Double(eligibleShares)
                bar.vw = vw
                bar.av = (priorCash + vw * Double(bar.v)) / (priorVolume + Double(bar.v))
            }
            frame.points.append(bar)
            if frame.points.count > 120 { frame.points.removeFirst() }
        }
        if pending.count > 48_000 {
            let trim = pending.count - 32_000
            evictedNS = max(evictedNS, pending.prefix(trim).compactMap(\.atNS).max() ?? 0)
            pending.removeFirst(trim)
        }
        finishStudies(in: &frame)
    }

    private func finishStudies(in frame: inout TickerFrame) {
        // Only the developing minute changes between authoritative updates.
        guard let end = frame.points.last, Int64(end.t.timeIntervalSince1970) == minute / Self.ns else { return }
        let sample = frame.points.suffix(20).map(\.c)
        let i = frame.points.count - 1
        if sample.count >= 9 { frame.points[i].s9 = sample.suffix(9).reduce(0,+)/9 }
        if sample.count == 20 {
            let mean = sample.reduce(0,+)/20
            let spread = 2 * sqrt(sample.reduce(0) { $0 + ($1-mean)*($1-mean) } / 20)
            frame.points[i].s20 = mean; frame.points[i].upper = mean+spread; frame.points[i].lower = mean-spread
        }
    }
}

@MainActor
final class TickerChartFeed: ObservableObject {
    @Published private(set) var frame: TickerFrame?
    @Published private(set) var status = ""
    private var source = ""
    private var sync = CandleSync()
    let book = ChartBook()
    let sound = PrintSound()
    private var wickDetector: ImbalanceDetector?
    private var wickArchive = WickArchive()
    private var wickSeries = ""
    private(set) var wicks = [Int64: ImbalanceWick]()

    func receive(_ packet: LiveTapePacket) {
        guard var next = frame, next.symbol == packet.symbol else { return }
        guard packet.state == "live" else { wickDetector = nil; return }
        book.accept(packet.quote)
        if wickDetector == nil { wickDetector = ImbalanceDetector(connectedAt: .now) }
        if let prints = packet.prints, !prints.isEmpty {
            for tick in prints {
                if let wick = wickDetector?.accept(tick, chart: next), wicks[wick.minute] == nil {
                    wicks[wick.minute] = wick
                    if wicks.count > 256, let oldest = wicks.keys.min() { wicks.removeValue(forKey: oldest) }
                    wickArchive.save(wick, for: wickSeries)
                    sound.playWick(wick)
                }
            }
            sync.apply(prints, to: &next)
            frame = next
        }
    }

    func monitor(_ address: String, ticker: String, active: Bool) async {
        let key = address + "|" + ticker
        if source != key { source = key; frame = nil; sync = CandleSync(); book.clear() }
        guard active else { return }
        guard !address.isEmpty else { status = "Connect to Ethan in Server to see this ticker."; return }
        guard let endpoint = try? ServerEndpoint(address),
              var parts = URLComponents(url: endpoint.http, resolvingAgainstBaseURL: false) else {
            status = "Check the address in Server."; return
        }
        parts.queryItems = [URLQueryItem(name: "view", value: "chart"), URLQueryItem(name: "symbol", value: ticker)]
        guard let url = parts.url else { return }
        status = frame == nil ? "Loading " + ticker + "…" : ""
        while !Task.isCancelled {
            var delay: UInt64 = 2
            do {
                var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
                request.setValue("application/json", forHTTPHeaderField: "Accept")
                let (raw, response) = try await URLSession.shared.data(for: request)
                try Task.checkCancellation()
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    let message = String(decoding: raw.prefix(180), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    throw ChartIssue(message.isEmpty || message.contains("<") ? "Ethan could not load the chart." : message)
                }
                guard let next = try? MarketSnapshot.wireDecoder().decode(TickerFrame.self, from: raw), next.symbol == ticker else {
                    throw ChartIssue("Update Ethan to the version that serves ticker charts.")
                }
                if frame?.feed != next.feed || frame?.day != next.day { book.clear() }
                let series = key + "|" + next.feed
                if wickSeries != series {
                    wickSeries = series
                    wicks = wickArchive.markers(for: series)
                    wickDetector = nil
                }
                book.accept(next.quote)
                frame = sync.reset(to: next, previous: frame); status = next.notice ?? ""
                if next.phase == "closed" { delay = 30 }
            } catch {
                guard !Task.isCancelled else { return }
                status = error is ChartIssue ? error.localizedDescription : "Chart disconnected · retrying Ethan"
                delay = 5
            }
            do { try await Task.sleep(nanoseconds: delay * 1_000_000_000) } catch { return }
        }
    }
}

private struct ChartIssue: LocalizedError {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}

struct LiveTapePacket: Decodable {
    let symbol, state: String
    let prints: [TickerFrame.Print]?
    let quote: ChartQuote?
}

@MainActor
final class LiveTapeFeed: ObservableObject {
    @Published private(set) var prints: [TickerFrame.Print] = []
    @Published private(set) var status = "Connecting"

    func monitor(address: String, ticker: String, active: Bool, sound: PrintSound, receive: (LiveTapePacket) -> Void) async {
        prints = []
        status = "Connecting"
        guard active, let endpoint = try? ServerEndpoint(address),
              var parts = URLComponents(url: endpoint.socket, resolvingAgainstBaseURL: false) else { return }
        parts.queryItems = [URLQueryItem(name: "view", value: "chart-tape"), URLQueryItem(name: "symbol", value: ticker)]
        guard let url = parts.url else { return }
        let decoder = MarketSnapshot.wireDecoder()
        while !Task.isCancelled {
            receive(LiveTapePacket(symbol: ticker, state: "waiting", prints: nil, quote: nil))
            let socket = URLSession.shared.webSocketTask(with: url)
            socket.resume()
            do {
                try await withTaskCancellationHandler {
                    defer { socket.cancel(with: .goingAway, reason: nil) }
                    while !Task.isCancelled {
                        let message = try await socket.receive()
                        try Task.checkCancellation()
                        let raw: Data
                        switch message {
                        case .data(let data): raw = data
                        case .string(let text): raw = Data(text.utf8)
                        @unknown default: continue
                        }
                        let packet = try decoder.decode(LiveTapePacket.self, from: raw)
                        guard packet.symbol == ticker else { throw ChartIssue("Unexpected ticker") }
                        receive(packet)
                        let label = packet.state == "live" ? "Live ticks" : "Waiting for feed"
                        if status != label { status = label }
                        if packet.state != "live" { prints.removeAll(); continue }
                        guard let ticks = packet.prints, !ticks.isEmpty else { continue }
                        // Preserve execution order even when timestamps coincide.
                        prints = Array((Array(ticks.suffix(9).reversed()) + prints).prefix(9))
                        sound.playBurst(ticks)
                    }
                } onCancel: { socket.cancel(with: .goingAway, reason: nil) }
            } catch {
                guard !Task.isCancelled else { return }
                prints.removeAll(); status = "Recent prints · retrying live feed"
            }
            do { try await Task.sleep(nanoseconds: 2_000_000_000) } catch { return }
        }
    }
}

// A short, ramped cue leaves the video and spoken-alert session under their existing controls.
@MainActor
final class PrintSound: ObservableObject {
    @Published private(set) var isEnabled: Bool
    private static let preference = "chartTapeSound"
    private let defaults: UserDefaults
    private var players: [Int: AVAudioPlayer] = [:]
    private var nextCue = 0.0
    private var rings: [Bool: AVAudioPlayer] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        isEnabled = defaults.object(forKey: Self.preference) as? Bool ?? true
    }

    func toggle() {
        isEnabled.toggle()
        if !isEnabled {
            for ring in rings.values { ring.stop() }
            for player in players.values { player.stop() }
            nextCue = 0
        }
        defaults.set(isEnabled, forKey: Self.preference)
    }

    @discardableResult
    func playWick(_ wick: ImbalanceWick, now: Date = .now) -> Bool {
        guard isEnabled, abs(now.timeIntervalSince1970 - Double(wick.confirmedMS) / 1000) <= 4 else { return false }
        let bullish = wick.bullish
        if rings[bullish] == nil,
           let url = Bundle.main.url(forResource: bullish ? "WickRingBull" : "WickRingBear", withExtension: "wav") {
            rings[bullish] = try? AVAudioPlayer(contentsOf: url)
            rings[bullish]?.volume = 0.72
        }
        rings[bullish]?.currentTime = 0
        return rings[bullish]?.play() ?? false
    }

    @discardableResult
    func playBurst(_ ticks: [TickerFrame.Print]) -> Bool {
        let clock = ProcessInfo.processInfo.systemUptime
        guard isEnabled, clock >= nextCue else { return false }
        let now = Date()
        guard let trade = ticks.filter({ abs($0.t.timeIntervalSince(now)) <= 4 })
            .max(by: { $0.s < $1.s }) else { return false }
        let direction = trade.side ?? 0
        nextCue = clock + 0.05
        if players[direction] == nil {
            let rate = 22050, count = 1102
            let frequency = direction > 0 ? 660.0 : direction < 0 ? 490.0 : 560.0
            var data = Data()
            func word<T: FixedWidthInteger>(_ value: T) {
                var le = value.littleEndian
                withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
            }
            func tag(_ text: String) { data.append(contentsOf: text.utf8) }
            tag("RIFF"); word(UInt32(36 + 2 * count)); tag("WAVE"); tag("fmt "); word(UInt32(16))
            word(UInt16(1)); word(UInt16(1)); word(UInt32(rate)); word(UInt32(2 * rate))
            word(UInt16(2)); word(UInt16(16)); tag("data"); word(UInt32(2 * count))
            for i in 0..<count {
                let t = Double(i) / Double(rate)
                let envelope = sin(.pi * Double(i) / Double(count))
                word(Int16(7000 * envelope * envelope * sin(2 * .pi * frequency * t)))
            }
            players[direction] = try? AVAudioPlayer(data: data)
        }
        players[direction]?.volume = Float(min(1, 0.38 + log10(Double(max(1, trade.s))) * 0.19))
        players[direction]?.currentTime = 0
        return players[direction]?.play() ?? false
    }
}
