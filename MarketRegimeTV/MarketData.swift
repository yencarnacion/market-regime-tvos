import Foundation

struct BidAsk: Decodable {
    let bid, ask: Double
    let asOf: Date
    let feed, state: String

    enum CodingKeys: String, CodingKey {
        case bid, ask, feed, state, asOf = "as_of"
    }
}

struct Quote: Decodable, Identifiable {
    let symbol: String
    let value: Double?
    let asOf: Date?
    let state: String
    var changePct: Double? = nil
    var change5mPct: Double? = nil
    var change15mPct: Double? = nil
    var previousClose: Double? = nil
    var phaseChangePct: Double? = nil
    var name: String? = nil
    var vsSPY: Double? = nil
    var bidAsk: BidAsk? = nil
    var feed: String? = nil
    var id: String { symbol }

    enum CodingKeys: String, CodingKey {
        case symbol, value, state, asOf = "as_of", changePct = "change_pct"
        case phaseChangePct = "phase_change_pct"
        case feed, bidAsk = "bid_ask"
        case previousClose = "previous_close", name, vsSPY = "vs_spy_pp"
        case change5mPct = "change_5m_pct", change15mPct = "change_15m_pct"
    }
}

struct Breadth: Decodable {
    let asOf: Date?
    let session: String?
    let universeSize, advancing, declining, unchanged, comparedToClose, aboveVWAP, comparedToVWAP: Int
    let aboveVWAPPct: Double?
    let state: String

    enum CodingKeys: String, CodingKey {
        case asOf = "as_of", session, universeSize = "universe_size", advancing, declining, unchanged
        case comparedToClose = "compared_to_close", aboveVWAP = "above_vwap"
        case comparedToVWAP = "compared_to_vwap", aboveVWAPPct = "above_vwap_pct", state
    }
}

struct Source: Decodable {
    let status: String
    var detail: String? = nil
}

struct MarketSnapshot: Decodable {
    let version: Int
    let generatedAt: Date
    let equityFeed, indexDataset: String
    let equities, indices: [Quote]
    let breadth: Breadth
    let sources: [String: Source]
    var benchmarkChart: SessionChart? = nil
    var sectors: [Quote]? = nil
    var sectorBenchmark: Quote? = nil
    var nasdaqETF: Quote? = nil
    var historyRevision: Int64? = nil
    var session: TradingSession? = nil
    var regime: RegimeReading? = nil
    var lastSession: SessionReview? = nil
    var macro: [Quote]? = nil
    var pressure: [PressurePoint]? = nil
    var announcement: SpokenEvent? = nil
    var vixChart: VIXSessionChart? = nil
    var phaseChart: PhasePrices? = nil
    var cachedCloses: ClosingPrices? = nil
    var vix: Quote? { indices.first { $0.symbol == "VIX" } }

    enum CodingKeys: String, CodingKey {
        case vixChart = "vix_chart", nasdaqETF = "nasdaq_etf", historyRevision = "history_revision"
        case session, regime, macro, announcement, lastSession = "last_session", pressure = "price_pressure", phaseChart = "phase_chart"
        case version = "schema_version", generatedAt = "generated_at", equityFeed = "equity_feed"
        case benchmarkChart = "benchmark_chart", sectors, sectorBenchmark = "sector_benchmark"
        case indexDataset = "index_dataset", equities, indices, breadth, sources
    }

    static func wireDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let field = try decoder.singleValueContainer()
            let raw = try field.decode(String.self)
            for fractional in [true, false] {
                if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: fractional).parse(raw) {
                    return date
                }
            }
            throw DecodingError.dataCorruptedError(in: field, debugDescription: "Invalid market timestamp")
        }
        return decoder
    }

    static func decode(_ data: Data) throws -> Self {
        let result = try wireDecoder().decode(Self.self, from: data)
        guard result.version == 1 else { throw FeedError.unsupportedVersion }
        return result
    }
}

enum FeedError: LocalizedError {
    case address, unsupportedVersion, invalidFrame
    var errorDescription: String? {
        switch self {
        case .address: return "Enter the server’s LAN address, such as 192.168.1.20:8080."
        case .unsupportedVersion: return "This server uses a different market API version."
        case .invalidFrame: return "The server sent an unreadable market snapshot."
        }
    }
}

struct ServerEndpoint: Equatable {
    let http: URL
    var socket: URL {
        var parts = URLComponents(url: http, resolvingAgainstBaseURL: false)!
        parts.scheme = parts.scheme == "https" ? "wss" : "ws"
        return parts.url!
    }

    init(_ input: String) throws {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let explicit = text.contains("://")
        guard !text.isEmpty, text.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              var parts = URLComponents(string: explicit ? text : "http://\(text)"),
              let scheme = parts.scheme?.lowercased(), ["http","https","ws","wss"].contains(scheme),
              let host = parts.host, !host.isEmpty, !host.contains("%"), parts.user == nil, parts.password == nil,
              parts.query == nil, parts.fragment == nil, (1...65535).contains(parts.port ?? 8080),
              ["", "/", "/api/v1/market", "/api/v1/market/"].contains(parts.path) else {
            throw FeedError.address
        }
        parts.scheme = ["https","wss"].contains(scheme) ? "https" : "http"
        if !explicit && parts.port == nil { parts.port = 8080 }
        parts.path = "/api/v1/market"
        guard let url = parts.url else { throw FeedError.address }
        http = url
    }
}

struct VIXPoint: Equatable {
    let time: Date
    let value: Double
}

struct RegularSessionPrices: Codable, Equatable {
    let start, end: Date
    var open: Double?
    var closes: [Double?] = []

    mutating func fillGaps(from cached: RegularSessionPrices?) {
        guard let cached, cached.start == start, cached.end == end else { return }
        if open == nil { open = cached.open }
        for i in cached.closes.indices where cached.closes[i] != nil {
            if i >= closes.count {
                closes.append(contentsOf: cached.closes[closes.count...])
                break
            }
            if closes[i] == nil { closes[i] = cached.closes[i] }
        }
    }

    mutating func record(_ value: Double, at date: Date, coveredFrom: Date?) {
        guard date >= start, date < end else { return }
        let index = Int(date.timeIntervalSince(start) / 60)
        guard index < 600 else { return }
        if closes.count <= index {
            closes.append(contentsOf: repeatElement(nil, count: index + 1 - closes.count))
        }
        if open == nil, index < 3, let coveredFrom, coveredFrom <= start {
            open = value
        }
        closes[index] = value
    }
}

struct VIXSessionChart: Codable, Equatable {
    var current: RegularSessionPrices
    var prior: RegularSessionPrices?
}

struct VIXChartCache: Codable {
    let address: String
    let chart: VIXSessionChart
}

struct VIXSpikeDetector {
    private var points: [VIXPoint] = []
    private var lastAlert: [Bool: Date] = [:]

    mutating func observe(_ quote: Quote?, now: Date) -> String? {
        guard let q = quote, q.symbol == "VIX", q.state == "current", let at = q.asOf,
              let value = q.value, value.isFinite, value > 0,
              (-2...45).contains(now.timeIntervalSince(at)) else {
            points.removeAll()
            return nil
        }
        if let previous = points.last {
            guard at > previous.time else { return nil }
            if at.timeIntervalSince(previous.time) > 60 { points.removeAll() }
        }
        points.removeAll { at.timeIntervalSince($0.time) > 300 }
        points.append(VIXPoint(time: at, value: value))
        guard points.count >= 4 else { return nil }
        // Two publications at each end keep a single bad print from triggering either direction.
        let confirming = points[points.count - 2].value
        for index in stride(from: points.count - 4, through: 0, by: -1) {
            let a = points[index], b = points[index + 1]
            let up = value > max(a.value, b.value)
            let base = up ? max(a.value, b.value) : min(a.value, b.value)
            let sustained = up ? min(value, confirming) - base : base - max(value, confirming)
            guard sustained + 1e-9 >= max(1, base * 0.05) else { continue }
            if let last = lastAlert[up], at.timeIntervalSince(last) < 600 { continue }
            lastAlert[up] = at
            points = Array(points.suffix(2))
            let seconds = Int(ceil(at.timeIntervalSince(a.time)))
            return "Spot VIX " + (up ? "jumped " : "fell ") + Format.number(abs(value - base))
                + " points to " + Format.number(value) + " in " + String(seconds) + " seconds."
        }
        return nil
    }
}

struct PriorSession: Decodable {
    let start, end: Date
    let closes: [String: [Double?]]
}

struct SessionChart: Decodable {
    var prior: PriorSession? = nil
    let start, end, through: Date
    let closes: [String: [Double?]]

    var previous_closes: [String:Double]? = nil
    func baseline(_ quote: Quote) -> Double? {
        if let cached = previous_closes?[quote.symbol] { return cached }
        guard let at = quote.asOf, Self.easternCalendar.isDate(start, inSameDayAs:at) else { return nil }
        return quote.previousClose
    }
    static let easternCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

}

func chartExtent(_ magnitude: Double) -> Double {
    let step = magnitude > 4 ? 1.0 : magnitude > 1 ? 0.5 : 0.25
    return max(step, ceil(magnitude / step) * step)
}

extension RegularSessionPrices {
    // Bars are stamped at the start of each minute. The last slot ends at the bell.
    var closingValue: Double? {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        guard minutes > 0, closes.count >= minutes else { return nil }
        return closes[minutes - 1]
    }
}

struct ClosingPrices: Codable, Equatable {
    let address: String
    let end: Date
    var prices: [String: Double]
}

struct RegularHistory {
    let session: RegularSessionPrices
    let prior: RegularSessionPrices?
    let reference: Double?

    var reportedClose: Double? = nil
    var priorReportedClose: Double? = nil

    func plotValues(_ day: RegularSessionPrices?, close: Double?) -> [Double?] {
        guard let day else { return [] }
        guard let close else { return day.closes }
        let count = Int(day.end.timeIntervalSince(day.start) / 60)
        guard (1...600).contains(count) else { return day.closes }
        var values = Array(day.closes.prefix(count))
        values.append(contentsOf: repeatElement(nil, count: count - values.count))
        values.append(close)
        return values
    }

    func timeRange(completed: Bool) -> String {
        let last = completed ? session.end : session.start.addingTimeInterval(Double(session.closes.count) * 60)
        return Format.time(session.start) + " – " + Format.time(min(last, session.end)) + " ET"
    }
}

extension MarketSnapshot {
    var showsRegularClose: Bool {
        switch session?.phase {
        case "regular": return false
        case "premarket", "afterhours", "overnight", "closed": return true
        default:
            guard let chart = benchmarkChart else { return false }
            return generatedAt < chart.start || generatedAt >= chart.end
        }
    }

    var overviewBreadth: Breadth? {
        if !showsRegularClose {
            if session?.phase == "regular", let date = session?.trade_date,
               let observed = breadth.session, observed != date { return nil }
            return breadth
        }
        guard let close = session?.last_close ?? lastSession?.close ?? benchmarkChart?.end,
              close <= generatedAt else { return nil }
        let saved = lastSession?.close == close ? lastSession?.breadth : nil
        return [breadth, saved].compactMap { $0 }.filter {
            guard let at = $0.asOf, at <= close,
                  SessionChart.easternCalendar.isDate(at, inSameDayAs: close) else { return false }
            return $0.comparedToClose > 0 || $0.comparedToVWAP > 0
        }.max { ($0.asOf ?? .distantPast) < ($1.asOf ?? .distantPast) }
    }

    func benchmarkHistory(_ quote: Quote) -> RegularHistory? {
        guard let chart = benchmarkChart else { return nil }
        let day = RegularSessionPrices(start: chart.start, end: chart.end, closes: chart.closes[quote.symbol] ?? [])
        let prior = chart.prior.map { RegularSessionPrices(start: $0.start, end: $0.end, closes: $0.closes[quote.symbol] ?? []) }
        let base = chart.baseline(quote)
        guard var history = regularHistory(day, prior: prior, reference: base) else { return nil }
        if history.prior != nil { history.priorReportedClose = base }
        if showsRegularClose {
            history.reportedClose = reportedClose(for: quote, at: history.session.end)
        }
        return history
    }

    func volatilityHistory(_ chart: VIXSessionChart?) -> RegularHistory? {
        guard let chart else { return nil }
        return regularHistory(chart.current, prior: chart.prior, reference: chart.current.open)
    }

    private func regularHistory(_ day: RegularSessionPrices, prior: RegularSessionPrices?, reference: Double?) -> RegularHistory? {
        if showsRegularClose {
            let lastClose = session?.last_close
            func matches(_ candidate: RegularSessionPrices) -> Bool {
                candidate.end <= generatedAt && (lastClose == nil || candidate.end == lastClose)
            }
            if matches(day) { return RegularHistory(session: day, prior: prior, reference: reference) }
            if let prior, matches(prior) { return RegularHistory(session: prior, prior: nil, reference: prior.open) }
            return nil
        }
        if session?.phase == "regular", let open = session?.start, open != day.start { return nil }
        return RegularHistory(session: day, prior: prior, reference: reference)
    }

    func reportedClose(for quote: Quote, at end: Date) -> Double? {
        let review = lastSession?.close == end ? lastSession : nil
        if let price = review?.prices?[quote.symbol], price > 0 { return price }
        // Older servers expose the same daily close via the phase comparison.
        if session?.last_close == end, let start = session?.start, let at = quote.asOf,
           at >= start, at <= generatedAt {
            switch session?.phase {
            case "premarket", "overnight":
                if let base = quote.previousClose, base > 0 { return base }
            case "afterhours":
                if start == end, at > end, let pct = quote.phaseChangePct, pct > -100, let value = quote.value, value > 0 {
                    return value / (1 + pct / 100)
                }
            default: break
            }
        }
        if cachedCloses?.end == end, let price = cachedCloses?.prices[quote.symbol] { return price }
        if let chart = benchmarkChart, chart.end == end, let base = chart.previous_closes?[quote.symbol] {
            let pct = quote.symbol == "SPY" ? review?.spy_pct : quote.symbol == "QQQ" ? review?.qqq_pct : nil
            if let pct { return base * (1 + pct / 100) }
        }
        return nil
    }

    // The live quote may continue for hours after the chart has stopped.
    func laterQuote(_ quote: Quote?, close: Date?) -> String? {
        guard showsRegularClose, let close = close ?? session?.last_close,
              let quote, let value = quote.value, let at = quote.asOf,
              at > close, at <= generatedAt else { return nil }
        if let session, session.phase == "overnight" {
            if let start = session.start, at < start { return nil }
            if let origin = quote.feed, origin != session.feed { return nil }
            if session.feed == "overnight" { return "Delayed last " + Format.number(value) + "  ·  " + Format.when(at) }
        }
        return "Latest " + Format.number(value) + "  ·  " + Format.when(at)
    }

    func overnightQuote(_ quote: Quote, held: Bool) -> String? {
        guard let session, session.phase == "overnight", let start = session.start,
              let book = quote.bidAsk, book.feed == session.feed, book.bid > 0, book.ask >= book.bid,
              book.asOf >= start, book.asOf <= generatedAt,
              session.end.map({ book.asOf < $0 }) ?? true else { return nil }
        let status = held ? "Held · " : book.state == "current" ? "" : "Stale · "
        return status + "Bid " + Format.number(book.bid) + "   Ask " + Format.number(book.ask)
            + "  ·  " + session.feedLabel + "  ·  " + Format.time(book.asOf) + " ET"
    }
}
