import XCTest
@testable import MarketRegimeTV

final class MarketRegimeTVTests: XCTestCase {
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
    func testSessionReturnsKeepTimeAndMissingBars() throws {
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
        XCTAssertEqual(chart.returns(for:spy), [-1,nil,1])
        XCTAssertEqual(chart.returns(for:spy,priorSession:true), [-2,0])
        let earlier = Quote(symbol:"SPY",value:100,asOf:chart.prior?.end,state:"stale",previousClose:98)
        XCTAssertTrue(chart.returns(for:earlier).isEmpty)
        XCTAssertEqual(s.sectors?.first?.vsSPY, 0.7)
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
    func testChartKeepsOnePointPerTimestampAndExpiresOldSession() {
        var h = VIXHistory()
        let start = Date()
        for (offset, value) in [(0,19.0),(0,20.0),(-1,29.0),(15,20.1)] {
            h.append(Quote(symbol:"VIX",value:value,asOf:start.addingTimeInterval(Double(offset)),state:"current"))
        }
        XCTAssertEqual(h.points.map(\.value),[20,20.1])
        h.append(Quote(symbol:"VIX",value:21,asOf:start.addingTimeInterval(1200),state:"current"))
        XCTAssertEqual(h.points.map(\.value),[21])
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
        var played=false
        for _ in 0..<120{
            if speech.status=="Speaking"{played=true}
            if played && speech.status=="Ready"{return}
            try await Task.sleep(for:.milliseconds(30))
        }
        XCTFail("Playback state: "+speech.status)
    }
}
