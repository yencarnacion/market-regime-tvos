import Foundation

struct Quote: Decodable, Identifiable {
    let symbol: String
    let value: Double?
    let asOf: Date?
    let state: String
    var changePct: Double? = nil
    var change5mPct: Double? = nil
    var change15mPct: Double? = nil
    var previousClose: Double? = nil
    var name: String? = nil
    var vsSPY: Double? = nil
    var id: String { symbol }

    enum CodingKeys: String, CodingKey {
        case symbol, value, state, asOf = "as_of", changePct = "change_pct"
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
    var session: TradingSession? = nil
    var regime: RegimeReading? = nil
    var lastSession: SessionReview? = nil
    var macro: [Quote]? = nil
    var pressure: [PressurePoint]? = nil
    var announcement: SpokenEvent? = nil
    var phaseChart: PhasePrices? = nil
    var vix: Quote? { indices.first { $0.symbol == "VIX" } }

    enum CodingKeys: String, CodingKey {
        case session, regime, macro, announcement, lastSession = "last_session", pressure = "price_pressure", phaseChart = "phase_chart"
        case version = "schema_version", generatedAt = "generated_at", equityFeed = "equity_feed"
        case benchmarkChart = "benchmark_chart", sectors, sectorBenchmark = "sector_benchmark"
        case indexDataset = "index_dataset", equities, indices, breadth, sources
    }

    static func decode(_ data: Data) throws -> Self {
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
        let result = try decoder.decode(Self.self, from: data)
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

struct VIXHistory {
    private(set) var points: [VIXPoint] = []

    mutating func append(_ quote: Quote?) {
        guard let quote, quote.symbol == "VIX", let t = quote.asOf, let value = quote.value,
              value.isFinite, quote.state != "unavailable" else { return }
        if let last = points.last {
            if t < last.time { return }
            if t == last.time {
                if value == last.value { return }
                points.removeLast()
            }
        }
        points.removeAll { t.timeIntervalSince($0.time) > 900 }
        points.append(VIXPoint(time: t, value: value))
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
    func returns(for quote: Quote, priorSession: Bool = false) -> [Double?] {
        guard let base = baseline(quote), base > 0 else { return [] }
        let series = priorSession ? prior?.closes[quote.symbol] : closes[quote.symbol]
        return (series ?? []).map { price in price.map { 100 * ($0 - base) / base } }
    }
    static let easternCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()
    var timeRange: String {
        let last = through > start ? through : end
        return Format.time(start) + " – " + Format.time(last) + " ET"
    }
}

func chartExtent(_ magnitude: Double) -> Double {
    let step = magnitude > 4 ? 1.0 : magnitude > 1 ? 0.5 : 0.25
    return max(step, ceil(magnitude / step) * step)
}
