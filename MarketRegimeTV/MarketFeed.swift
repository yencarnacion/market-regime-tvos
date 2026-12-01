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
    private(set) var history = VIXHistory()
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.string(forKey: Self.preference) ?? ""
        address = saved
        state = saved.isEmpty ? .demo : .connecting
        if address.isEmpty {
            snapshot = Demo.snapshot
            history = Demo.history
        }
    }

    var suggestedAddress: String {
        address.isEmpty ? defaults.string(forKey: "lastMarketServerURL") ?? "" : address
    }

    func connect(_ input: String) throws {
        let url = try ServerEndpoint(input).http.absoluteString
        if address != url { snapshot = nil; history = VIXHistory() }
        defaults.set(url, forKey: Self.preference)
        defaults.set(url, forKey: "lastMarketServerURL")
        address = url
        state = .connecting
        revision += 1
    }

    func demo() {
        defaults.removeObject(forKey: Self.preference)
        address = ""
        state = .demo
        history = Demo.history
        snapshot = Demo.snapshot
        revision += 1
    }

    func monitor(active: Bool) async {
        let run = revision
        guard !address.isEmpty else { return }
        guard active else { state = .paused; return }
        guard let endpoint = try? ServerEndpoint(address) else {
            state = .retrying(FeedError.address.localizedDescription)
            return
        }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.waitsForConnectivity = false
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var delay = 1
        state = .connecting
        while !Task.isCancelled && run == revision {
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
                        let fresh = try MarketSnapshot.decode(data)
                        history.append(fresh.vix)
                        snapshot = fresh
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
