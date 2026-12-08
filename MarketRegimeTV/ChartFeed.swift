import AVFoundation
import Foundation
import SwiftUI

struct TickerFrame: Decodable {
    let symbol, phase, feed, day: String
    let asOf, anchor, volumeStart: Date
    let lastAt: Date?
    let last, previousClose, regularClose, low, high, rangeLast: Double?
    let volume, minuteVolume: Int?
    let notice: String?
    let points: [Candle]
    let prints: [Print]

    struct Candle: Decodable {
        let t: Date
        let o, h, l, c: Double
        let v: Int
        let s9, s20, upper, lower, av: Double?
        let anchor: Int
    }

    struct Print: Decodable {
        let t: Date
        let p: Double
        let s: Int
        let x: String
        let side: Int?
        let basis: String?
        let seq: UInt64?
    }

    var change: Double? {
        guard let last, let previousClose, previousClose > 0 else { return nil }
        return 100 * (last / previousClose - 1)
    }
}

@MainActor
final class TickerChartFeed: ObservableObject {
    @Published private(set) var frame: TickerFrame?
    @Published private(set) var status = ""
    private var source = ""

    func monitor(_ address: String, ticker: String, active: Bool) async {
        let key = address + "|" + ticker
        if source != key { source = key; frame = nil }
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
                frame = next; status = next.notice ?? ""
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
}

@MainActor
final class LiveTapeFeed: ObservableObject {
    @Published private(set) var prints: [TickerFrame.Print] = []
    @Published private(set) var status = "Connecting"
    private let sound = PrintSound()

    func monitor(address: String, ticker: String, active: Bool, audible: () -> Bool) async {
        prints = []
        status = "Connecting"
        guard active, let endpoint = try? ServerEndpoint(address),
              var parts = URLComponents(url: endpoint.socket, resolvingAgainstBaseURL: false) else { return }
        parts.queryItems = [URLQueryItem(name: "view", value: "chart-tape"), URLQueryItem(name: "symbol", value: ticker)]
        guard let url = parts.url else { return }
        let decoder = MarketSnapshot.wireDecoder()
        while !Task.isCancelled {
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
                        let label = packet.state == "live" ? "Live ticks" : "Waiting for feed"
                        if status != label { status = label }
                        if packet.state != "live" { prints.removeAll(); continue }
                        guard let ticks = packet.prints, !ticks.isEmpty else { continue }
                        // Preserve execution order even when timestamps coincide.
                        prints = Array((Array(ticks.suffix(9).reversed()) + prints).prefix(9))
                        if audible() { sound.playBurst(ticks) }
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
final class PrintSound {
    private var players: [Int: AVAudioPlayer] = [:]

    private var nextCue = 0.0

    @discardableResult
    func playBurst(_ ticks: [TickerFrame.Print]) -> Bool {
        let clock = ProcessInfo.processInfo.systemUptime
        guard clock >= nextCue else { return false }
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
