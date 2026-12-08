import Foundation

struct ImbalanceWick: Codable, Equatable {
    let minute: Int64   // Unix seconds at the start of C2
    let confirmedMS: Int64
    let open, extreme: Double
    var bullish: Bool { extreme < open }
}

struct ImbalanceDetector {
    private var firstWholeMinute: Int64
    private var minute: Int64 = -1
    private var firstMS: Int64 = 0, closeMS: Int64 = 0, lastMS: Int64 = 0
    private var open = 0.0, close = 0.0, extreme = 0.0, limit = 0.0
    private var direction = 0.0
    private var sequence: UInt64?

    init(connectedAt time: Date) {
        firstWholeMinute = Int64(ceil(time.timeIntervalSince1970 / 60)) * 60
    }

    mutating func accept(_ tick: TickerFrame.Print, chart: TickerFrame) -> ImbalanceWick? {
        guard let ns = tick.atNS, ns > 0 else { return nil }
        let ms = ns / 1_000_000
        let bucket = ms / 60_000 * 60
        if let seq = tick.seq {
            if let previous = sequence {
                if seq <= previous { return nil }
                if seq - previous > 1 {
                    firstWholeMinute = max(firstWholeMinute, max(bucket, minute) + 60)
                    direction = 0
                }
            }
            sequence = seq
        }
        let oc = tick.priceEligible == true
        let hl = oc || tick.wickRangeEligible
        let price = tick.p
        guard (oc || hl), price.isFinite, price > 0, tick.s > 0 else { return nil }

        if bucket != minute {
            guard bucket > minute, oc else { return nil }
            let prior = bucket - 60
            var c1Open = 0.0, c1Close = 0.0
            if minute == prior && minute >= firstWholeMinute {
                c1Open = open
                c1Close = close
            } else if let bar = chart.points.last(where: { Int64($0.t.timeIntervalSince1970) == prior }) {
                // The opening minute of a connection may have started before we subscribed.
                c1Open = bar.o
                c1Close = minute == prior && Double(closeMS) >= chart.asOf.timeIntervalSince1970 * 1000 ? close : bar.c
            }
            let body = c1Close - c1Open
            direction = bucket >= firstWholeMinute && body != 0 ? (body > 0 ? 1 : -1) : 0
            let boundary = c1Close.addingProduct(-0.15, body)
            limit = direction > 0 ? boundary.nextDown : boundary.nextUp
            minute = bucket
            firstMS = ms; closeMS = ms; lastMS = ms
            open = price; close = price; extreme = price
            return nil
        }
        if oc {
            if ms < firstMS { open = price; firstMS = ms }
            if ms >= closeMS { close = price; closeMS = ms }
        }
        if ms < lastMS { direction = 0; return nil }
        lastMS = ms
        guard direction != 0 else { return nil }
        guard ms - bucket * 1000 <= 15_000, direction * (price - limit) >= 0 else {
            direction = 0
            return nil
        }
        let move = direction * (price - open)
        if move < 0 {
            if hl && direction * (price - extreme) < 0 { extreme = price }
            return nil
        }
        if extreme == open {
            if move > 0 { direction = 0 }
            return nil
        }
        guard oc else { return nil }
        direction = 0
        return ImbalanceWick(minute: bucket, confirmedMS: ms, open: open, extreme: extreme)
    }
}

private extension TickerFrame.Print {
    // Tape Reading Tool also admits range-only sales for the excursion. An
    // accompanying odd-lot, average-price or unknown condition still excludes it.
    var wickRangeEligible: Bool {
        guard let conditions = c, !conditions.isEmpty else { return false }
        var rangeOnly = false
        for code in conditions {
            switch code {
            case "4", "G", "P", "Z": rangeOnly = true
            case " ", "@", "A", "D", "E", "F", "K", "L", "O", "T", "X", "Y", "5", "6": break
            case "B" where z == "C": break
            default: return false
            }
        }
        return rangeOnly
    }
}

// Save only confirmed trade sequences. Restoring a chart never replays its audio.
struct WickArchive {
    private struct Entry: Codable {
        let series: String
        let wick: ImbalanceWick
    }
    private static let key = "confirmedChartImbalanceWicks"
    private let defaults: UserDefaults
    private var entries: [Entry]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        entries = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }

    func markers(for series: String) -> [Int64: ImbalanceWick] {
        entries.filter { $0.series == series }.reduce(into: [:]) { $0[$1.wick.minute] = $1.wick }
    }

    mutating func save(_ wick: ImbalanceWick, for series: String) {
        entries.append(Entry(series: series, wick: wick))
        if entries.count > 512 { entries.removeFirst(entries.count - 512) }
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: Self.key) }
    }
}
