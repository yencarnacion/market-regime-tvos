import XCTest
@testable import MarketRegimeTV

final class ImbalanceWickTests: XCTestCase {
    private let base: Int64 = 1_800_000_000_000
    private func time(_ ms: Int64) -> Date { Date(timeIntervalSince1970: Double(ms) / 1000) }
    private func tick(_ offset: Int64, _ p: Double, oc: Bool = true, codes: [String]? = nil, seq: UInt64? = nil) -> TickerFrame.Print {
        .init(t: time(base + offset), p: p, s: 10, x: "Q", side: 0, basis: nil, seq: seq,
              priceEligible: oc, atNS: (base + offset) * 1_000_000, c: codes)
    }
    private func chart(priorOpen: Double, priorClose: Double = 50, gap: Int64 = 60_000) -> TickerFrame {
        let start = time(base - gap)
        let bar = TickerFrame.Candle(t: start, o: priorOpen, h: max(priorOpen, priorClose), l: min(priorOpen, priorClose),
                                     c: priorClose, v: 20, anchor: 0)
        return .init(symbol: "XYZ", phase: "regular", feed: "sip", day: "fixture", asOf: time(base - 1),
                     anchor: start, volumeStart: start, notice: nil, points: [bar], candleSeed: nil, quote: nil, prints: [])
    }

    func testTapeReadingToolBoundariesInBothDirections() {
        for sign in [1.0, -1.0] {
            func signal(body: Double = 1, depth: Double = 0.15, reclaim: Double = 0, at: Int64 = 15_000,
                        c2Open: Double = 50, gap: Int64 = 60_000) -> ImbalanceWick? {
                let frame = chart(priorOpen: 50 - sign * body, gap: gap)
                var detector = ImbalanceDetector(connectedAt: time(base - 1))
                XCTAssertNil(detector.accept(tick(0, c2Open), chart: frame))
                XCTAssertNil(detector.accept(tick(1, c2Open), chart: frame))
                XCTAssertNil(detector.accept(tick(2, c2Open - sign * depth), chart: frame))
                return detector.accept(tick(at, c2Open + sign * reclaim), chart: frame)
            }
            XCTAssertEqual(signal(), ImbalanceWick(minute: base / 1000, confirmedMS: base + 15_000, open: 50, extreme: 50 - sign * 0.15))
            XCTAssertNotNil(signal(body: 0.01, depth: 0.001, reclaim: 0.02, at: 50))
            XCTAssertNil(signal(depth: 0.1501))
            XCTAssertNil(signal(at: 15_001))
            XCTAssertNil(signal(reclaim: -0.01))
            XCTAssertNil(signal(body: 0))
            XCTAssertNil(signal(depth: 0))
            XCTAssertNil(signal(depth: -0.01))
            XCTAssertNil(signal(depth: 0.02, c2Open: 50 - sign * 0.14))
            XCTAssertNil(signal(gap: 120_000))
        }
    }

    func testTradeOrderEligibilityFirstMoveAndStreamContinuity() {
        let frame = chart(priorOpen: 49)
        func observe(_ prints: [TickerFrame.Print], connected: Int64 = -1) -> [ImbalanceWick] {
            var detector = ImbalanceDetector(connectedAt: time(base + connected))
            return prints.compactMap { detector.accept($0, chart: frame) }
        }
        let open = tick(0, 50), dip = tick(20, 49.92), reclaim = tick(30, 50)
        let expected = ImbalanceWick(minute: base / 1000, confirmedMS: base + 30, open: 50, extreme: 49.92)
        XCTAssertEqual(observe([open, dip, reclaim, tick(50, 48), tick(60, 51)]), [expected])
        XCTAssertEqual(observe([open, tick(10, 60, oc: false, codes: ["I"]), dip, reclaim]), [expected])
        XCTAssertTrue(observe([open, tick(10, 49.92, oc: false, codes: ["I", "4"]), reclaim]).isEmpty)
        XCTAssertTrue(observe([open, tick(10, 50.01), dip, reclaim]).isEmpty)
        XCTAssertTrue(observe([open, tick(10, 49.8), dip, reclaim]).isEmpty)
        XCTAssertTrue(observe([open, dip, tick(19, 50), reclaim]).isEmpty)
        XCTAssertTrue(observe([open, dip, reclaim], connected: 1).isEmpty)
        XCTAssertTrue(observe([tick(0, 50, seq: 4), tick(20, 49.92, seq: 6), tick(30, 50, seq: 7)]).isEmpty)
        XCTAssertEqual(observe([open, tick(30, 49.92, oc: false, codes: ["@", "4"]), reclaim]), [expected])
        XCTAssertTrue(observe([open, dip, tick(30, 50, oc: false, codes: ["4"])]).isEmpty)
    }

    @MainActor
    func testObservedMinuteBodyArchiveAndIndependentRing() throws {
        let name = "WickTests." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let frame = chart(priorOpen: 60, gap: 300_000)
        var detector = ImbalanceDetector(connectedAt: time(base - 60_001))
        let prints = [tick(-60_000, 49), tick(-1, 50), tick(0, 50), tick(300, 49.9), tick(400, 50.02)]
        let wick = try XCTUnwrap(prints.compactMap { detector.accept($0, chart: frame) }.first)
        var archive = WickArchive(defaults: defaults)
        archive.save(wick, for: "server|XYZ|sip")
        let restored = WickArchive(defaults: defaults)
        XCTAssertEqual(restored.markers(for: "server|XYZ|sip")[base / 1000], wick)
        XCTAssertTrue(restored.markers(for: "server|SPY|sip").isEmpty)
        let sound = PrintSound(defaults: defaults)
        XCTAssertTrue(sound.playWick(wick, now: time(base + 401)))
        sound.toggle()
        XCTAssertFalse(sound.playWick(wick, now: time(base + 402)))
        sound.toggle()
        XCTAssertFalse(sound.playWick(wick, now: time(base + 10_000)))
        XCTAssertTrue(sound.playWick(.init(minute: wick.minute, confirmedMS: wick.confirmedMS, open: 50, extreme: 50.1), now: time(base + 403)))
    }
}
