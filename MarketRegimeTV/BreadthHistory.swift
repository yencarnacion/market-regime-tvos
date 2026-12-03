import Foundation

struct BreadthPoint: Codable {
    let at: Date
    let advancing, declining, unchanged, aboveVWAP, comparedToVWAP: Int
    var comparedToClose: Int { advancing + declining + unchanged }

    init?(_ b: Breadth) {
        guard let at = b.asOf, b.comparedToClose > 0 || b.comparedToVWAP > 0,
              min(b.advancing, b.declining, b.unchanged, b.aboveVWAP) >= 0,
              b.advancing + b.declining + b.unchanged == b.comparedToClose,
              b.aboveVWAP <= b.comparedToVWAP else { return nil }
        self.at = at
        advancing = b.advancing
        declining = b.declining
        unchanged = b.unchanged
        aboveVWAP = b.aboveVWAP
        comparedToVWAP = b.comparedToVWAP
    }
}

enum BreadthMetric: String, CaseIterable {
    case vwap = "Above VWAP", advancing = "Advancing", declining = "Declining", unchanged = "Unchanged"

    func count(_ p: BreadthPoint) -> Int {
        switch self {
        case .vwap: return p.aboveVWAP
        case .advancing: return p.advancing
        case .declining: return p.declining
        case .unchanged: return p.unchanged
        }
    }

    func share(_ p: BreadthPoint) -> Double? {
        let eligible = self == .vwap ? p.comparedToVWAP : p.comparedToClose
        return eligible > 0 ? Double(count(p)) / Double(eligible) : nil
    }
}

struct BreadthDay: Codable {
    let start, end: Date
    // Observed series keep the last reading per minute. A seeded bar reconstruction
    // has a separate cadence and remains immutable after the session closes.
    var stepMinutes = 1
    var points: [BreadthPoint] = []
    var universeSize: Int?
    var barEstimates: [BreadthPoint]?

    struct PlotPoint {
        let point: BreadthPoint
        let estimated: Bool
    }

    var plotPoints: [PlotPoint] {
        if stepMinutes > 1 { return points.map { PlotPoint(point: $0, estimated: true) } }
        let measured = points.map { PlotPoint(point: $0, estimated: false) }
        guard let bars = barEstimates, !bars.isEmpty else { return measured }
        let observedMinutes = Set(points.map { minute($0.at) })
        let missing = bars.filter { !observedMinutes.contains(minute($0.at.addingTimeInterval(-0.001))) }
        return (measured + missing.map { PlotPoint(point: $0, estimated: true) }).sorted { $0.point.at < $1.point.at }
    }

    mutating func record(_ point: BreadthPoint) -> Bool {
        guard stepMinutes == 1, point.at >= start, point.at <= end else { return false }
        if let last = points.last {
            guard point.at > last.at else { return false }
            if minute(last.at) == minute(point.at) {
                points[points.count - 1] = point
                return true
            }
        }
        points.append(point)
        return true
    }

    private func minute(_ t: Date) -> Int {
        min(Int(t.timeIntervalSince(start) / 60), max(0, Int(end.timeIntervalSince(start) / 60) - 1))
    }

    func connects(_ earlier: Date, _ later: Date) -> Bool {
        // Completed bar estimates are timestamped at the end of each interval.
        if stepMinutes > 1 { return later.timeIntervalSince(earlier) == Double(stepMinutes * 60) }
        return minute(later) - minute(earlier) == 1 && later.timeIntervalSince(earlier) <= 90
    }
}

struct BreadthCache: Codable {
    let address: String
    let day: BreadthDay
    var previous: BreadthDay?
}

extension MarketSnapshot {
    var breadthSessionBounds: DateInterval? {
        if session?.phase == "regular", let start = session?.start, let end = session?.end, start < end {
            return DateInterval(start: start, end: end)
        }
        guard let chart = benchmarkChart else { return nil }
        let close = showsRegularClose ? session?.last_close ?? lastSession?.close ?? chart.end : chart.end
        if chart.end == close, chart.start < close { return DateInterval(start: chart.start, end: close) }
        if let prior = chart.prior, prior.end == close, prior.start < close {
            return DateInterval(start: prior.start, end: close)
        }
        return nil
    }
}

// The three majority measures share a scale anchored on 50%. Unchanged stocks
// have a zero-based scale of their own, labelled on the plot.
struct BreadthScale {
    let majority: ClosedRange<Double>
    let unchanged: ClosedRange<Double>

    init(points: [BreadthPoint]) {
        var low = 0.45, high = 0.55, flat = 0.05
        for p in points {
            for metric in [BreadthMetric.vwap, .advancing, .declining] {
                if let v = metric.share(p) { low = min(low, v); high = max(high, v) }
            }
            if let v = BreadthMetric.unchanged.share(p) { flat = max(flat, v) }
        }
        majority = floor(low * 10) / 10...ceil(high * 10) / 10
        unchanged = 0...min(1, ceil(flat * 20) / 20)
    }

    func range(for metric: BreadthMetric) -> ClosedRange<Double> {
        metric == .unchanged ? unchanged : majority
    }
}

struct BreadthArchiveResponse: Decodable {
    let version: Int
    let revision: Int64
    let sessions: [ArchivedSession]

    struct ArchivedSession: Decodable {
        let open, close: Date
        let observed, barEstimates: [Breadth]

        enum CodingKeys: String, CodingKey {
            case open, close, observed, barEstimates = "bar_estimates"
        }

        func merged(with local: BreadthDay?) -> BreadthDay {
            var day = BreadthDay(start: open, end: close)
            day.universeSize = (observed.last ?? barEstimates.last)?.universeSize
            let cached = local.flatMap { $0.start == open && $0.end == close ? $0 : nil }
            day.universeSize = day.universeSize ?? cached?.universeSize
            let estimates = barEstimates.compactMap(BreadthPoint.init)
                .filter { $0.at > open && $0.at <= close }.sorted { $0.at < $1.at }
            day.barEstimates = estimates.isEmpty ? (cached?.barEstimates ?? (cached?.stepMinutes == 5 ? cached?.points : nil)) : estimates
            var points = observed.compactMap(BreadthPoint.init)
            if let local, local.start == open, local.end == close, local.stepMinutes == 1 {
                points.append(contentsOf: local.points)
            }
            for p in points.sorted(by: { $0.at < $1.at }) { _ = day.record(p) }
            return day
        }
    }
}
