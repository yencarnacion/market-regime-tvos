import SwiftUI
import XCTest
@testable import MarketRegimeTV

final class MarketRegimeTVTests: XCTestCase {
    func testOvernightBookUsesActiveFeedAndKeepsFridayClose() throws {
        let now = try Date("2026-12-07T02:05:00Z", strategy: .iso8601)
        let start = now.addingTimeInterval(-300)
        let close = try Date("2026-12-04T21:00:00Z", strategy: .iso8601)
        var s = MarketSnapshot(version: 1, generatedAt: now, equityFeed: "sip", indexDataset: "",
                               equities: [], indices: [], breadth: Demo.snapshot.breadth, sources: [:],
                               session: TradingSession(phase: "overnight", venue: "overnight", feed: "sip",
                                                       start: start, last_close: close))
        s.lastSession = SessionReview(date: "2026-12-04", close: close, spy_pct: nil, qqq_pct: nil,
                                      prices: ["SPY": 100], regime: nil, breadth: nil)
        let row = Data(#"{"symbol":"SPY","state":"stale","value":99,"as_of":"2026-12-04T22:00:00Z","bid_ask":{"feed":"sip","state":"current","bid":103.1,"ask":103.4,"as_of":"2026-12-07T02:05:00Z"}}"#.utf8)
        let q = try MarketSnapshot.wireDecoder().decode(Quote.self, from: row)
        let reading = BenchmarkReading(q, history: nil, snapshot: s, held: false)
        XCTAssertEqual(reading.price, 100)
        XCTAssertEqual(reading.note, "Bid 103.10   Ask 103.40  ·  SIP  ·  9:05 PM ET")
        XCTAssertNil(s.laterQuote(q, close: close))
        XCTAssertTrue(s.overnightQuote(q, held: true)?.hasPrefix("Held") == true)
        s.session?.feed = "boats"
        XCTAssertNil(s.overnightQuote(q, held: false))
        s.session?.feed = "sip"
        s.session?.phase = "premarket"
        XCTAssertNil(s.overnightQuote(q, held: false))
    }

    func testRotationUpgradeChangesTheOldDefaultOnceAndKeepsOtherChoices() throws {
        let suite = "RotationTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(OverviewRotation.defaultSeconds, 15)
        for (before, after) in [(45, 15), (30, 30), (60, 60), (90, 90)] {
            defaults.removePersistentDomain(forName: suite)
            defaults.set(before, forKey: OverviewRotation.key)
            OverviewRotation.migrate(defaults)
            XCTAssertEqual(defaults.integer(forKey: OverviewRotation.key), after)
            defaults.set(45, forKey: OverviewRotation.key)
            OverviewRotation.migrate(defaults)
            XCTAssertEqual(defaults.integer(forKey: OverviewRotation.key), 45)
        }
    }

    func testOverviewBreadthUsesTheLastRegularSessionAfterRestart() throws {
        let close = try Date("2026-12-02T21:00:00Z", strategy: .iso8601)
        let observed = close.addingTimeInterval(-28)
        let saved = Breadth(asOf: observed, session: "2026-12-02", universeSize: 3000, advancing: 1665,
                            declining: 1251, unchanged: 61, comparedToClose: 2977, aboveVWAP: 1443,
                            comparedToVWAP: 2977, aboveVWAPPct: 48.47, state: "")
        let empty = Breadth(asOf: nil, session: nil, universeSize: 0, advancing: 0, declining: 0,
                            unchanged: 0, comparedToClose: 0, aboveVWAP: 0, comparedToVWAP: 0,
                            aboveVWAPPct: nil, state: "unavailable")
        var s = MarketSnapshot(version: 1, generatedAt: close.addingTimeInterval(3600), equityFeed: "sip",
                               indexDataset: "", equities: [], indices: [], breadth: empty, sources: [:])
        s.lastSession = SessionReview(date: "2026-12-02", close: close, spy_pct: nil, qqq_pct: nil, regime: nil, breadth: saved)
        for phase in ["afterhours", "overnight", "premarket", "closed"] {
            s.session = TradingSession(phase: phase, venue: phase, feed: "sip", last_close: close)
            XCTAssertEqual(s.overviewBreadth?.asOf, observed, phase)
            XCTAssertEqual(s.overviewBreadth?.advancing, 1665, phase)
        }
        s.session?.phase = "regular"
        XCTAssertNil(s.overviewBreadth?.asOf)
        s.session?.phase = "afterhours"
        s.session?.last_close = close.addingTimeInterval(-86400)
        XCTAssertNil(s.overviewBreadth)
    }

    func testBreadthHistoryUsesSessionTimeAndIndependentDenominators() throws {
        let start = try Date("2026-11-27T14:30:00Z", strategy: .iso8601)
        let end = start.addingTimeInterval(210 * 60)
        func point(_ offset: Double, vw: Int = 8, eligible: Int = 10) throws -> BreadthPoint {
            try XCTUnwrap(BreadthPoint(Breadth(asOf: start.addingTimeInterval(offset), session: "2026-11-27",
                                             universeSize: 20, advancing: 12, declining: 7, unchanged: 1,
                                             comparedToClose: 20, aboveVWAP: vw, comparedToVWAP: eligible,
                                             aboveVWAPPct: nil, state: "current")))
        }
        var day = BreadthDay(start: start, end: end)
        XCTAssertFalse(try day.record(point(-1)))
        XCTAssertTrue(try day.record(point(10)))
        XCTAssertTrue(try day.record(point(50)))
        XCTAssertFalse(try day.record(point(45)))
        XCTAssertTrue(try day.record(point(80)))
        XCTAssertTrue(try day.record(point(240, vw: 0, eligible: 0)))
        XCTAssertEqual(day.points.count, 3)
        XCTAssertTrue(day.connects(day.points[0].at, day.points[1].at))
        XCTAssertFalse(day.connects(day.points[1].at, day.points[2].at))
        XCTAssertEqual(BreadthMetric.vwap.share(day.points[0]), 0.8)
        XCTAssertEqual(BreadthMetric.advancing.share(day.points[0]), 0.6)
        XCTAssertNil(BreadthMetric.vwap.share(day.points[2]))
        XCTAssertFalse(try day.record(point(210 * 60 + 1)))
        var frame = Demo.snapshot
        frame.session = TradingSession(phase: "regular", venue: "regular", feed: "sip", start: start, end: end)
        XCTAssertEqual(frame.breadthSessionBounds?.end, end)
        frame.session?.phase = "premarket"
        frame.session?.last_close = start.addingTimeInterval(-86400)
        XCTAssertNil(frame.breadthSessionBounds)
        let scale = BreadthScale(points: day.points)
        XCTAssertEqual(scale.range(for: .advancing), scale.range(for: .declining))
        XCTAssertTrue(scale.range(for: .vwap).contains(0.5))
        XCTAssertTrue(scale.range(for: .unchanged).contains(0.05))
        day.stepMinutes = 5
        XCTAssertFalse(try day.record(point(300)))
        let restored = try JSONDecoder().decode(BreadthDay.self, from: JSONEncoder().encode(day))
        XCTAssertEqual(restored.points.last?.at, day.points.last?.at)
    }

    func testArchiveDecodesAndPrefersObservedMinutes() throws {
        let estimate = #"{"as_of":"2026-12-02T14:35:00Z","universe_size":10,"advancing":6,"declining":3,"unchanged":1,"compared_to_close":10,"above_vwap":5,"compared_to_vwap":9,"state":"estimated"}"#
        let observed = estimate.replacingOccurrences(of: "14:35:00", with: "14:34:50").replacingOccurrences(of: "estimated", with: "current")
        let second = estimate.replacingOccurrences(of: "14:35:00", with: "14:40:00")
        let wire = """
        {"version":1,"revision":12,"sessions":[{"open":"2026-12-02T14:30:00Z","close":"2026-12-02T21:00:00Z","observed":[\(observed)],"bar_estimates":[\(estimate),\(second)]}]}
        """
        let archive = try MarketSnapshot.wireDecoder().decode(BreadthArchiveResponse.self, from: Data(wire.utf8))
        let session = try XCTUnwrap(archive.sessions.first)
        let day = session.merged(with: nil)
        XCTAssertEqual(day.plotPoints.map(\.estimated), [false, true])
        XCTAssertEqual(day.plotPoints.first?.point.at, session.observed.first?.asOf)
        let empty = BreadthArchiveResponse.ArchivedSession(open: day.start, close: day.end, observed: [], barEstimates: [])
        XCTAssertEqual(empty.merged(with: day).plotPoints.count, 2)
        XCTAssertEqual(day.universeSize, 10)
    }

    func testCustomRotationAcceptsPositiveWholeSeconds() {
        XCTAssertEqual(OverviewRotation.seconds(from: " 7 "), 7)
        XCTAssertEqual(OverviewRotation.seconds(from: "0042"), 42)
        for invalid in ["", "0", "-1", "2.5", "5s", "9999999999999999999999"] {
            XCTAssertNil(OverviewRotation.seconds(from: invalid), invalid)
        }
    }

    func testGoSnapshotWithNanosecondsAndUnavailableValues() throws {
        let data = Data(#"""
        {"schema_version":1,"generated_at":"2026-11-30T15:30:00.123456789Z","equity_feed":"sip","index_dataset":"DBIX.CORE",
        "sources":{"databento":{"status":"partial","detail":"missing symbol"}},
        "equities":[{"symbol":"SPY","value":null,"as_of":null,"state":"unavailable"}],
        "indices":[{"symbol":"VIX","value":19.5,"as_of":"2026-11-30T15:30:00Z","state":"stale","change_5m_pct":-2.3}],
        "breadth":{"universe":"configured_symbols","as_of":null,"universe_size":4,"advancing":0,"declining":0,"unchanged":0,
        "compared_to_close":0,"above_vwap":0,"compared_to_vwap":0,"above_vwap_pct":null,"state":"unavailable"}}
        """#.utf8)
        let s = try MarketSnapshot.decode(data)
        XCTAssertEqual(s.vix?.change5mPct, -2.3)
        XCTAssertNil(s.breadth.aboveVWAPPct)
        XCTAssertNil(s.equities.first?.value)
        XCTAssertEqual(s.sources["databento"]?.status, "partial")
        let invalid = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\"schema_version\":1", with: "\"schema_version\":2")
        XCTAssertThrowsError(try MarketSnapshot.decode(Data(invalid.utf8)))
    }
    func testSessionPricesKeepTimeAndMissingBars() throws {
        let data = Data(#"""
        {"schema_version":1,"generated_at":"2026-11-30T19:00:00Z","equity_feed":"sip","index_dataset":"DBIX.CORE","sources":{},
         "equities":[{"symbol":"SPY","value":101,"as_of":"2026-11-30T19:00:00Z","state":"current","previous_close":100}],
         "indices":[],"sectors":[{"symbol":"XLK","state":"current","name":"Technology","change_pct":1.7,"vs_spy_pp":0.7}],
         "breadth":{"universe_size":0,"advancing":0,"declining":0,"unchanged":0,"compared_to_close":0,"above_vwap":0,"compared_to_vwap":0,"state":"unavailable"},
         "benchmark_chart":{"prior":{"start":"2026-11-27T14:30:00Z","end":"2026-11-27T18:00:00Z","closes":{"SPY":[98,100]}},
         "start":"2026-11-30T14:30:00Z","end":"2026-11-30T21:00:00Z","through":"2026-11-30T14:33:00Z","closes":{"SPY":[99,null,101]}}}
        """#.utf8)
        let s = try MarketSnapshot.decode(data)
        let chart = try XCTUnwrap(s.benchmarkChart)
        let spy = try XCTUnwrap(s.equities.first)
        let history = try XCTUnwrap(s.benchmarkHistory(spy))
        XCTAssertEqual(history.session.closes, [99,nil,101])
        XCTAssertEqual(history.prior?.closes, [98,100])
        XCTAssertEqual(history.reference, 100)
        let earlier = Quote(symbol:"SPY",value:100,asOf:chart.prior?.end,state:"stale",previousClose:98)
        XCTAssertNil(chart.baseline(earlier))
        XCTAssertEqual(s.benchmarkHistory(earlier)?.session.closes, [99,nil,101])
        XCTAssertEqual(s.sectors?.first?.vsSPY, 0.7)
    }

    func testClosePersistsThroughPremarketAndWeekendWithLaterQuoteSeparate() throws {
        let open = try Date("2026-11-27T14:30:00Z", strategy: .iso8601)
        let earlyClose = open.addingTimeInterval(210 * 60)
        var bars = [Double?](repeating: 104, count: 210)
        bars[209] = 105
        let day = RegularSessionPrices(start: open, end: earlyClose, open: 103, closes: bars)
        var data = Demo.snapshot
        data.benchmarkChart = SessionChart(start: open, end: earlyClose, through: earlyClose,
                                           closes: ["SPY": bars], previous_closes: ["SPY": 100])
        let vix = VIXSessionChart(current: day)
        for (phase, timestamp) in [("afterhours", "2026-11-27T18:00:00Z"),
                                   ("closed", "2026-11-28T15:00:00Z"),
                                   ("overnight", "2026-11-30T02:00:00Z"),
                                   ("premarket", "2026-11-30T14:29:59Z")] {
            let now = try Date(timestamp, strategy: .iso8601)
            data = MarketSnapshot(version: 1, generatedAt: now, equityFeed: "sip", indexDataset: "",
                                  equities: [], indices: [], breadth: data.breadth, sources: [:],
                                  benchmarkChart: data.benchmarkChart, session: TradingSession(phase: phase, venue: phase, feed: "sip", last_close: earlyClose))
            data.lastSession = SessionReview(date: "2026-11-27", close: earlyClose, spy_pct: nil, qqq_pct: nil,
                                             prices: ["SPY": 105.25], regime: nil, breadth: nil)
            let q = Quote(symbol: "SPY", value: 108, asOf: now, state: "current", changePct: 8, previousClose: 105)
            let history = try XCTUnwrap(data.benchmarkHistory(q))
            XCTAssertEqual(history.session.closingValue, 105)
            XCTAssertEqual(history.timeRange(completed: true), "9:30 AM – 1:00 PM ET")
            let reading = BenchmarkReading(q, history: history, snapshot: data, held: false)
            XCTAssertEqual(reading.price, 105.25)
            XCTAssertEqual(reading.percent, 5.25)
            let plotted = history.plotValues(history.session, close: history.reportedClose)
            XCTAssertEqual(plotted.count, 211)
            XCTAssertEqual(plotted[209], 105)
            XCTAssertEqual(plotted[210], 105.25)
            XCTAssertEqual(reading.note?.hasPrefix("Latest 108.00"), now == earlyClose ? nil : true)
            XCTAssertEqual(data.volatilityHistory(vix)?.session.closingValue, 105)
        }
        bars[209] = nil
        let missing = RegularSessionPrices(start: open, end: earlyClose, closes: bars)
        XCTAssertNil(missing.closingValue)
        XCTAssertNil(RegularSessionPrices(start: open, end: earlyClose, closes: [104]).closingValue)
        let wrongDay = VIXSessionChart(current: RegularSessionPrices(start: open.addingTimeInterval(86400), end: earlyClose.addingTimeInterval(86400)), prior: missing)
        XCTAssertEqual(data.volatilityHistory(wrongDay)?.session.start, open)
        XCTAssertNil(data.volatilityHistory(wrongDay)?.session.closingValue)
    }

    func testOpeningBellAndFourPMSelectTheCorrectPrice() throws {
        let open = try Date("2026-12-01T14:30:00Z", strategy: .iso8601)
        let close = try Date("2026-12-01T21:00:00Z", strategy: .iso8601)
        var bars = [Double?](repeating: 110, count: 390)
        bars[389] = 111
        let chart = SessionChart(start: open, end: close, through: close, closes: ["SPY": bars], previous_closes: ["SPY": 100])
        for (phase, now) in [("regular", open), ("afterhours", close.addingTimeInterval(60))] {
            let s = MarketSnapshot(version: 1, generatedAt: now, equityFeed: "sip", indexDataset: "", equities: [], indices: [],
                                   breadth: Demo.snapshot.breadth, sources: [:], benchmarkChart: chart,
                                   session: TradingSession(phase: phase, venue: phase, feed: "sip", start: phase == "regular" ? open : close,
                                                           last_close: phase == "regular" ? close.addingTimeInterval(-86400) : close))
            let quote = Quote(symbol: "SPY", value: 114, asOf: now, state: "current", phaseChangePct: (114.0 / 112.0 - 1) * 100)
            let h = s.benchmarkHistory(quote)
            let r = BenchmarkReading(quote, history: h, snapshot: s, held: false)
            XCTAssertEqual(try XCTUnwrap(r.price), phase == "regular" ? 114 : 112, accuracy: 0.000001)
            XCTAssertEqual(try XCTUnwrap(r.percent), phase == "regular" ? 14 : 12, accuracy: 0.000001)
            XCTAssertEqual(r.note?.hasPrefix("Latest 114.00"), phase == "regular" ? nil : true)
        }
    }

    func testOlderServerPremarketCloseAndExplicitFinalMinuteFallback() throws {
        let now = try Date("2026-12-01T13:00:00Z", strategy: .iso8601)
        let close = try Date("2026-11-30T21:00:00Z", strategy: .iso8601)
        let open = close.addingTimeInterval(-390 * 60)
        let chart = SessionChart(start: open, end: close, through: close, closes: ["IWM": Array(repeating: 98, count: 390)],
                                 previous_closes: ["IWM": 97])
        var s = MarketSnapshot(version: 1, generatedAt: now, equityFeed: "sip", indexDataset: "", equities: [], indices: [],
                               breadth: Demo.snapshot.breadth, sources: [:], benchmarkChart: chart,
                               session: TradingSession(phase: "premarket", venue: "premarket", feed: "sip",
                                                       start: now.addingTimeInterval(-4*3600), last_close: close))
        let q = Quote(symbol: "IWM", value: 102, asOf: now, state: "current", previousClose: 99)
        XCTAssertEqual(s.benchmarkHistory(q)?.reportedClose, 99)
        s.session?.phase = "closed"
        let fallback = BenchmarkReading(q, history: s.benchmarkHistory(q), snapshot: s, held: false)
        XCTAssertEqual(fallback.price, 98)
        XCTAssertTrue(fallback.note?.hasPrefix("Final minute") == true)
        s.cachedCloses = ClosingPrices(address: "test", end: close, prices: ["IWM": 99])
        XCTAssertEqual(s.benchmarkHistory(q)?.reportedClose, 99)
    }

    func testEachPlotUsesItsObservedPricesEvenWithAnOffScaleReference() throws {
        let start = Date()
        let quiet = RegularSessionPrices(start: start, end: start.addingTimeInterval(180), closes: [735.10, nil, 735.24])
        let history = RegularHistory(session: quiet, prior: nil, reference: 700)
        let scale = try XCTUnwrap(PriceScale(history))
        XCTAssertEqual(scale.low, 735.10, accuracy: 0.0001)
        XCTAssertEqual(scale.high, 735.24, accuracy: 0.0001)
        let flat = RegularSessionPrices(start: start, end: quiet.end, closes: [19,19])
        let flatScale = try XCTUnwrap(PriceScale(RegularHistory(session: flat, prior: nil, reference: nil)))
        XCTAssertLessThan(flatScale.low, 19)
        XCTAssertGreaterThan(flatScale.high, 19)
    }

    @MainActor func testSectorRankingPutsMissingAndStaleBelowCurrent() {
        let rows = [("XLU", "current", -0.5), ("XLK", "stale", 2.0), ("XLB", "current", 1.5),
                    ("XLE", "current", nil)].map { Quote(symbol:$0.0,value:nil,asOf:nil,state:$0.1,changePct:$0.2) }
        XCTAssertEqual(SectorBoard.ranked(rows).map(\.symbol), ["XLB","XLU","XLE","XLK"])
    }

    func testAddressForms() throws {
        XCTAssertEqual(try ServerEndpoint("ubuntu.local").socket.absoluteString, "ws://ubuntu.local:8080/api/v1/market")
        XCTAssertEqual(try ServerEndpoint("192.168.1.20:8091").http.port, 8091)
        XCTAssertEqual(try ServerEndpoint("http://[fd00::1]:8080/").socket.scheme,"ws")
        XCTAssertEqual(try ServerEndpoint("wss://market.example/api/v1/market").http.scheme, "https")
        for bad in ["", "invalid host", "ftp://host", "http://user:pass@host", "http://host/other", "host:70000"] {
            XCTAssertThrowsError(try ServerEndpoint(bad))
        }
    }
    func testVIXRegularSessionPreservesMissingMinutesAndTrueOpen() {
        let start = Date()
        var day = RegularSessionPrices(start: start, end: start.addingTimeInterval(210 * 60))
        day.record(20, at: start.addingTimeInterval(61), coveredFrom: start)
        day.record(20.5, at: start.addingTimeInterval(75), coveredFrom: start)
        day.record(19, at: start.addingTimeInterval(180), coveredFrom: start)
        day.record(99, at: day.end, coveredFrom: start)
        XCTAssertEqual(day.open, 20)
        XCTAssertEqual(day.closes, [nil,20.5,nil,19])
        var late = RegularSessionPrices(start: start, end: day.end)
        late.record(21, at: start.addingTimeInterval(80), coveredFrom: start.addingTimeInterval(65))
        XCTAssertNil(late.open)
    }

    func testVIXAlertsRequireConfirmedFreshMovesInBothDirections() {
        let start = Date()
        var detector = VIXSpikeDetector()
        func send(_ offset: Int, _ value: Double, state: String = "current", lag: Double = 0) -> String? {
            let at = start.addingTimeInterval(Double(offset))
            return detector.observe(Quote(symbol: "VIX", value: value, asOf: at, state: state), now: at.addingTimeInterval(lag))
        }
        for (t,v) in [(0,20.0),(15,20.0),(30,25.0),(45,20.0),(60,20.0),(75,20.95),(90,20.95),(105,21.0)] {
            XCTAssertNil(send(t,v))
        }
        XCTAssertNil(send(105,21.2))
        XCTAssertTrue(send(120,21.2)?.contains("jumped") == true)
        XCTAssertNil(send(135,19.8))
        XCTAssertTrue(send(150,19.8)?.contains("fell") == true)
        XCTAssertNil(send(165,22))
        XCTAssertNil(send(180,22)) // same-direction cooldown
        XCTAssertNil(send(195,30,state:"stale"))
        XCTAssertNil(send(210,12,lag:90))
        XCTAssertNil(send(900,25))
        XCTAssertNil(send(915,25))
        XCTAssertNil(send(930,26)) // one point alone is under five percent
        XCTAssertNil(send(945,26))
        XCTAssertNil(send(1200,32))
        XCTAssertNil(send(1215,32))
    }
    @MainActor func testDemoNeverReplacesFailedConnection() throws {
        let name = "MarketRegimeTVTests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName:name))
        defer { defaults.removePersistentDomain(forName:name) }
        let feed = MarketFeed(defaults:defaults)
        XCTAssertEqual(feed.state,.demo)
        try feed.connect("ubuntu.local")
        XCTAssertEqual(feed.state,.connecting)
        XCTAssertNil(feed.snapshot)
        XCTAssertEqual(MarketFeed(defaults:defaults).address,feed.address)
        feed.demo()
        XCTAssertEqual(feed.suggestedAddress,"http://ubuntu.local:8080/api/v1/market")
    }
}

final class RegimeClockAndVoiceTests:XCTestCase {
    func testNewYorkClockIndependentOfDeviceZone() throws {
        let winter=try Date("2026-12-07T02:00:00Z",strategy:.iso8601)
        let summer=try Date("2026-07-07T02:00:00Z",strategy:.iso8601)
        XCTAssertEqual(Format.when(winter),"Dec 6 · 9:00 PM ET")
        XCTAssertEqual(Format.when(summer),"Jul 6 · 10:00 PM ET")
    }
    func testWallClockShowsNewYorkSecondsAcrossMidnightAndDaylightSaving() throws {
        let beforeMidnight = try Date("2026-12-02T04:59:59Z", strategy: .iso8601)
        XCTAssertEqual(Format.clockDate(beforeMidnight), "Tue, Dec 1")
        XCTAssertEqual(Format.clockTime(beforeMidnight), "11:59:59 PM")
        let midnight = beforeMidnight.addingTimeInterval(1)
        XCTAssertEqual(Format.clockDate(midnight), "Wed, Dec 2")
        XCTAssertEqual(Format.clockTime(midnight), "12:00:00 AM")
        let springForward = try Date("2026-03-08T07:00:00Z", strategy: .iso8601)
        XCTAssertEqual(Format.clockTime(springForward.addingTimeInterval(-1)), "1:59:59 AM")
        XCTAssertEqual(Format.clockTime(springForward), "3:00:00 AM")
    }
    func testVoiceSkipsBacklogDuplicatesAndDisconnectedChanges(){
        var gate=AlertGate()
        let now=Date()
        let event=SpokenEvent(id:"one",at:now,text:"Uno")
        XCTAssertFalse(gate.accept(event,active:true,address:"A",now:now))
        let next=SpokenEvent(id:"two",at:now,text:"Dos")
        XCTAssertTrue(gate.accept(next,active:true,address:"A",now:now))
        XCTAssertFalse(gate.accept(next,active:true,address:"A",now:now))
        XCTAssertFalse(gate.accept(next,active:false,address:"A",now:now))
        XCTAssertFalse(gate.accept(next,active:true,address:"A",now:now))
        XCTAssertFalse(gate.accept(event,active:true,address:"A",now:now.addingTimeInterval(80)))
    }
    func testEnglishSpeechFromCurrentAndLegacyServers() throws {
        let old = SpokenEvent(id: "one", at: Date(), text: "Sesgo bajista. Condiciones mixtas para rupturas y desfavorables para la reversión al precio medio ponderado por volumen. Cobertura limitada.")
        XCTAssertEqual(old.englishText, "Equity bias is bearish. Conditions for directional breakouts are mixed. Conditions for reversion to volume-weighted average price are unfavorable. Market data coverage is limited.")
        let json = #"{"id":"two","at":0,"text":"Equity bias is bullish.","language":"en"}"#
        XCTAssertEqual(try JSONDecoder().decode(SpokenEvent.self, from: Data(json.utf8)).englishText, "Equity bias is bullish.")
        XCTAssertNil(SpokenEvent(id: "three", at: Date(), text: "Mensaje desconocido").englishText)
    }
}

private final class AudioFixture:URLProtocol {
    override class func canInit(with request:URLRequest)->Bool {true}
    override class func canonicalRequest(for request:URLRequest)->URLRequest {request}
    override func startLoading(){
        let header=String("RIFF").utf8
        var wave=Data(header)
        func u32(_ n:UInt32){withUnsafeBytes(of:n.littleEndian){wave.append(contentsOf:$0)}}
        func u16(_ n:UInt16){withUnsafeBytes(of:n.littleEndian){wave.append(contentsOf:$0)}}
        u32(36+8000);wave.append(contentsOf:"WAVEfmt ".utf8);u32(16);u16(1);u16(1);u32(8000);u32(16000);u16(2);u16(16)
        wave.append(contentsOf:"data".utf8);u32(8000);wave.append(Data(repeating:0,count:8000))
        var payload = request.httpBody
        if payload == nil, let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 1024)
            var bytesRead = stream.read(&buffer, maxLength: buffer.count)
            while bytesRead > 0 {
                data.append(contentsOf: buffer.prefix(bytesRead))
                bytesRead = stream.read(&buffer, maxLength: buffer.count)
            }
            payload = data
        }
        let body = payload.flatMap { try? JSONDecoder().decode([String:String].self, from: $0) }
        XCTAssertEqual(body?["response_format"], "wav")
        XCTAssertEqual(body?["input"], "Voice test.")
        XCTAssertTrue(["af_", "am_", "bf_", "bm_"].contains { body?["voice"]?.hasPrefix($0) == true })
        let valid=request.httpMethod=="POST" && request.url?.path=="/v1/audio/speech" && request.value(forHTTPHeaderField:"Content-Type")=="application/json"
        client?.urlProtocol(self,didReceive:HTTPURLResponse(url:request.url!,statusCode:valid ? 200:400,httpVersion:nil,headerFields:["Content-Type":"audio/wav"])!,cacheStoragePolicy:.notAllowed)
        client?.urlProtocol(self,didLoad:wave)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading(){}
}
extension RegimeClockAndVoiceTests {
    @MainActor func testKokoroResponsePlaysAndFinishes() async throws {
        let config=URLSessionConfiguration.ephemeral
        config.protocolClasses=[AudioFixture.self]
        let session=URLSession(configuration:config)
        defer{session.invalidateAndCancel()}
        let speech=RegimeSpeech(session:session)
        speech.speak("Voice test.")
        XCTAssertNil(speech.playingAlert)
        var played=false
        for _ in 0..<120{
            if speech.status=="Speaking"{
                XCTAssertEqual(speech.playingAlert?.message, "Voice test.")
                played=true
            }
            if played && speech.status=="Ready"{
                XCTAssertNil(speech.playingAlert)
                return
            }
            try await Task.sleep(for:.milliseconds(30))
        }
        XCTFail("Playback state: "+speech.status)
    }
}

final class LiveTapeSoundTests: XCTestCase {
    @MainActor
    func testFreshTradePlaybackBurstLimitAndPersistentMute() async throws {
        let suite = "LiveTapeSoundTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let sound = PrintSound(defaults: defaults)
        func tick(_ side: Int, _ age: Double = 0) -> TickerFrame.Print {
            .init(t: Date().addingTimeInterval(-age), p: 100, s: 250, x: "Q", side: side, basis: "tick", seq: nil)
        }
        XCTAssertFalse(sound.playBurst([tick(1, 10)]))
        XCTAssertTrue(sound.playBurst([tick(1)]))
        XCTAssertFalse(sound.playBurst([tick(-1)]))
        try await Task.sleep(nanoseconds: 80_000_000)
        XCTAssertTrue(sound.playBurst([tick(-1)]))

        sound.toggle()
        // Let the burst limiter expire, so only mute can suppress these fresh trades.
        try await Task.sleep(for: .milliseconds(80))
        for side in [-1, 0, 1] {
            XCTAssertFalse(sound.playBurst([tick(side)]))
        }
        let reopened = PrintSound(defaults: defaults)
        XCTAssertFalse(reopened.isEnabled)
        XCTAssertFalse(reopened.playBurst([tick(1)]))

        sound.toggle()
        XCTAssertTrue(sound.playBurst([tick(1)]))
        XCTAssertTrue(PrintSound(defaults: defaults).isEnabled)
    }
}

final class CandleSyncTests: XCTestCase {
    private let minute: Int64 = 1_800_000_000_000_000_000
    private func date(_ ns: Int64) -> Date { Date(timeIntervalSince1970: Double(ns) / 1e9) }
    private func print(_ ns: Int64, _ key: String, _ price: Double, _ size: Int, priceOK: Bool = true) -> TickerFrame.Print {
        .init(t: date(ns), p: price, s: size, x: "Q", side: 1, basis: nil, seq: nil,
              priceEligible: priceOK, volumeEligible: true, atNS: ns, tradeKey: key)
    }
    private func baseline(through: Int64, keys: [String], volume: Int, close: Double) -> TickerFrame {
        let t = date(minute), anchor = t.addingTimeInterval(-3600)
        let bar = TickerFrame.Candle(t: t, o: 100, h: max(100,close), l: min(100,close), c: close, v: volume,
                                     s9: nil, s20: nil, upper: nil, lower: nil, av: 100, anchor: Int(anchor.timeIntervalSince1970))
        let seed = CandleSync.Seed(through: through, firstPriceNS: minute, lastPriceNS: through,
                    keys: keys, eligibleVolume: volume, eligibleCash: Double(volume)*close,
                    priorAnchorVolume: 100, priorAnchorCash: 10000, open: anchor, close: t.addingTimeInterval(3600), start4: t.addingTimeInterval(-8*3600))
        return .init(symbol: "XYZ", phase: "regular", feed: "sip", day: "fixture", asOf: date(through), anchor: anchor,
                     volumeStart: seed.start4, lastAt: date(through), last: close, previousClose: 99, regularClose: nil, low: 99, high: max(100,close),
                     rangeLast: close, volume: 100+volume, minuteVolume: volume, notice: nil, points: [bar], candleSeed: seed, quote: nil, prints: [])
    }
    func testOverlapSameNanosecondAndOddLots() {
        var sync = CandleSync()
        let ns = minute + 80
        let snapshot = baseline(through: ns, keys: ["known"], volume: 10, close: 100)
        var f = sync.reset(to: snapshot, previous: nil)
        sync.apply([print(ns,"known",100,10),print(ns,"different",101,3),print(ns+1,"odd",140,4,priceOK:false)], to: &f)
        XCTAssertEqual(f.points.last?.o,100); XCTAssertEqual(f.points.last?.c,101); XCTAssertEqual(f.points.last?.h,101)
        XCTAssertEqual(f.last,140); XCTAssertEqual(f.minuteVolume,17); XCTAssertEqual(f.volume,117)
        f = sync.reset(to:snapshot,previous:f)
        XCTAssertEqual(f.points.last?.c,101); XCTAssertEqual(f.points.last?.v,17)
        let captured = baseline(through:ns,keys:["known","different"],volume:13,close:101)
        f = sync.reset(to:captured,previous:f)
        XCTAssertEqual(f.minuteVolume,17); XCTAssertEqual(f.volume,117)
        sync.apply([print(ns+4,"new",105,5),print(ns+3,"late",98,2)],to:&f)
        XCTAssertEqual(f.points.last?.c,105); XCTAssertEqual(f.points.last?.h,105); XCTAssertEqual(f.points.last?.l,98); XCTAssertEqual(f.minuteVolume,24)
    }

    func testMinuteStartsWithVolumeOnlyUntilEligibleTrade() {
        let ns = minute + 60_000_000_000
        var sync = CandleSync()
        var f = sync.reset(to:baseline(through:minute+2,keys:["initial"],volume:10,close:100),previous:nil)
        sync.apply([print(ns,"odd",222,3,priceOK:false)],to:&f)
        XCTAssertEqual(f.points.count,1); XCTAssertEqual(f.points.last?.c,100); XCTAssertEqual(f.minuteVolume,3)
        sync.apply([print(ns+1,"first",110,100)],to:&f)
        XCTAssertEqual(f.points.count,2); XCTAssertEqual(f.points.last?.o,110); XCTAssertEqual(f.points.last?.h,110)
        XCTAssertEqual(f.points.last?.l,110); XCTAssertEqual(f.points.last?.c,110); XCTAssertEqual(f.points.last?.v,103); XCTAssertEqual(f.volume,213)
    }

    func testSpreadNeedsBothSidesAndAllowsALockedBook() {
        func spread(_ b: Double,_ a: Double) -> Double? { ChartQuote(t:.now,bp:b,ap:a,bs:100,as:10).spread }
        XCTAssertEqual(spread(10,10.02) ?? -1,0.02,accuracy:0.0000001)
        XCTAssertEqual(spread(10,10),0); XCTAssertNil(spread(10,0)); XCTAssertNil(spread(0,10)); XCTAssertNil(spread(10.02,10))
    }
}

final class QuoteLayoutTests: XCTestCase {
    @MainActor func testStableSizeForMissingSmallLargeAndHeldQuotes() {
        let time = Date()
        let quotes: [ChartQuote?] = [
            nil,
            ChartQuote(t: time, bp: 9, ap: 9.01, bs: 1, as: 20),
            ChartQuote(t: time, bp: 700.1234, ap: 700.1278, bs: 1234567, as: 9999999),
            ChartQuote(t: time.addingTimeInterval(-60), bp: 123456.78, ap: 123456.80, bs: 0, as: 1)
        ]
        for width in [CGFloat(1000)] {
            for textSize: DynamicTypeSize in [.large, .accessibility2] {
                let sizes = quotes.map { quote in
                    let book = ChartBook()
                    book.accept(quote)
                    let view = LevelOneHeader(book: book).environment(\.dynamicTypeSize, textSize).fixedSize()
                    return UIHostingController(rootView: view).sizeThatFits(in: CGSize(width: width, height: 800))
                }
                XCTAssertGreaterThan(sizes[0].height, 0)
                for size in sizes.dropFirst() {
                    XCTAssertEqual(size.width, sizes[0].width, accuracy: 0.5)
                    XCTAssertEqual(size.height, sizes[0].height, accuracy: 0.5)
                }
            }
        }
    }
}
