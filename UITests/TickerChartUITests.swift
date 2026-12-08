import CryptoKit
import Foundation
import Network
import XCTest

final class TickerChartUITests: XCTestCase {
    func testPinnedChartControlsAndLayout() throws {
        continueAfterFailure = false
        let server = try NWListener(using: .tcp, on: .any)
        let queue = DispatchQueue(label: "Chart UI test server")
        let ready = expectation(description: "Fixture listening")
        server.stateUpdateHandler = { if case .ready = $0 { ready.fulfill() } }
        // Access the connection only on the fixture's serial queue.
        final class TapeConnection { var peer: NWConnection? }
        let tape = TapeConnection()
        let sample = try fixture()
        server.newConnectionHandler = { peer in
            peer.start(queue: queue)
            peer.receive(minimumIncompleteLength: 1, maximumLength: 8192) { raw, _, _, _ in
                let path = String(decoding: raw ?? Data(), as: UTF8.self)
                if path.contains("view=chart-tape") {
                    tape.peer = peer
                    Self.sendTapeFixture(request: path, peer: peer)
                    return
                }
                let isChart = path.contains("view=chart")
                let body = isChart ? sample : Data()
                var reply = Data("HTTP/1.1 \(isChart ? "200 OK" : "503 Unavailable")\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
                reply.append(body)
                peer.send(content: reply, completion: .contentProcessed { _ in peer.cancel() })
            }
        }
        server.start(queue: queue)
        defer { server.cancel() }
        wait(for: [ready], timeout: 8)
        let port = try XCTUnwrap(server.port)
        let app = XCUIApplication()
        app.launchArguments = ["-marketServerURL", "http://127.0.0.1:\(port.rawValue)", "-sectorRotationSeconds", "1", "-chartTicker", "SPY"]
        app.launch()
        let remote = XCUIRemote.shared
        let chart = app.buttons["Chart"]
        XCTAssertTrue(chart.waitForExistence(timeout: 8))
        for _ in 0..<7 where !chart.hasFocus { remote.press(.right) }
        XCTAssertTrue(chart.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Time & Sales"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["11:29:59.178"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["11:29:59.123"].exists)
        for label in ["Below bid","At bid","Between bid and ask","At ask","Above ask"] {
            XCTAssertTrue(app.staticTexts[label].exists, label)
        }
        XCTAssertTrue(app.staticTexts["33,317"].exists)
        let ask = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Ask × shares", "720.01 × 45")).firstMatch
        XCTAssertTrue(ask.waitForExistence(timeout: 4))
        let spread = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "Spread", "$0.02")).firstMatch
        XCTAssertTrue(spread.exists)
        let sinceOpen = app.staticTexts["Volume since 4 AM"]
        let currentMinute = app.staticTexts["Current minute volume"]
        let plot = app.descendants(matching: .any)["tickerCandlePlot"].firstMatch
        let range = app.descendants(matching: .any)["chartSessionRange"].firstMatch
        XCTAssertTrue(sinceOpen.exists && currentMinute.exists && range.exists && plot.exists)
        XCTAssertGreaterThan(sinceOpen.frame.minY, app.staticTexts["11:29:59.178"].frame.maxY)
        XCTAssertGreaterThan(currentMinute.frame.minY, sinceOpen.frame.maxY)
        XCTAssertGreaterThan(sinceOpen.frame.minX, plot.frame.maxX)
        XCTAssertGreaterThan(plot.frame.maxY, sinceOpen.frame.minY)
        XCTAssertTrue((plot.value as? String)?.contains("Close 720.00") == true)
        XCTAssertGreaterThan(plot.frame.height, app.frame.height * 0.40)
        XCTAssertLessThan(range.frame.maxX, sinceOpen.frame.minX)
        XCTAssertGreaterThan(range.frame.minY, currentMinute.frame.maxY)
        XCTAssertTrue(range.label.contains("Prior close") && range.label.contains("+0.42%"))
        let videoMute = app.buttons["videoMute"]
        XCTAssertTrue(videoMute.exists)
        let initialVideoAction = videoMute.label
        let initiallyOn = app.buttons["Mute tape"].exists
        let sound = app.buttons[initiallyOn ? "Mute tape" : "Enable tape sound"]
        for _ in 0..<3 where !sound.hasFocus { remote.press(.down) }
        if !sound.hasFocus { remote.press(.right) }
        XCTAssertTrue(sound.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.buttons[initiallyOn ? "Enable tape sound" : "Mute tape"].waitForExistence(timeout: 3))
        XCTAssertEqual(videoMute.label, initialVideoAction)
        remote.press(.select)
        XCTAssertTrue(sound.waitForExistence(timeout: 3))
        let windows = [30, 60, 120]
        let initial = try XCTUnwrap(windows.firstIndex { app.buttons["Chart window, \($0) minutes"].exists })
        let chartWindow = app.buttons["Chart window, \(windows[initial]) minutes"]
        if !chartWindow.hasFocus { remote.press(.up) }
        XCTAssertTrue(chartWindow.hasFocus)
        for step in 1...windows.count {
            remote.press(.select)
            let minutes = windows[(initial + step) % windows.count]
            XCTAssertTrue(app.buttons["Chart window, \(minutes) minutes"].waitForExistence(timeout: 3))
            if minutes == 30 {
                let shot = XCTAttachment(screenshot: app.screenshot())
                shot.name = "30 minute chart at 1080p"; shot.lifetime = .keepAlways; add(shot)
            }
        }
        // Two complete opening sequences on the socket used by the mute test.
        // Future market timestamps keep the fixture independent of the wall-clock minute.
        queue.async {
            let minute = Int64(Date().timeIntervalSince1970 / 60 + 1) * 60
            let prices = [719.0, 720.0, 720.0, 719.90, 720.03, 720.01, 719.0, 719.0, 719.08, 719.0]
            let offsets: [Int64] = [0, 59, 60, 61, 62, 120, 179, 180, 181, 182]
            let format = ISO8601DateFormatter()
            let ticks: [[String: Any]] = prices.indices.map { i in
                let second = minute + offsets[i]
                return ["p": prices[i], "s": 100, "seq": i + 6, "x": "Q", "tradeKey": "wick/\(i)",
                        "priceEligible": true, "volumeEligible": true, "atNS": second * 1_000_000_000,
                        "t": format.string(from: Date(timeIntervalSince1970: Double(second)))]
            }
            let packet = Self.wireFrame(["symbol": "SPY", "state": "live", "prints": ticks])
            tape.peer?.send(content: packet, completion: .contentProcessed { _ in })
        }
        let marked = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", "Bearish imbalance wick"), object: plot)
        XCTAssertEqual(XCTWaiter.wait(for: [marked], timeout: 5), .completed)
        let wicks = XCTAttachment(screenshot: app.screenshot())
        wicks.name = "Confirmed yellow and violet wicks"; wicks.lifetime = .keepAlways; add(wicks)

        let ticker = app.buttons["Change ticker"]
        remote.press(.left)
        XCTAssertTrue(ticker.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.textFields["Stock or ETF symbol"].waitForExistence(timeout: 4))
    }

    func testLiveEthanTickerWhenConfigured() throws {
        let address = try XCTUnwrapOrSkipChartServer()
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-marketServerURL", address, "-sectorRotationSeconds", "1", "-chartTicker", "AAPL"]
        app.launch()
        let chart = app.buttons["Chart"]
        XCTAssertTrue(chart.waitForExistence(timeout: 8))
        let remote = XCUIRemote.shared
        for _ in 0..<12 where !chart.hasFocus { remote.press(.right) }
        XCTAssertTrue(chart.hasFocus)
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Time & Sales"].waitForExistence(timeout: 18))
        XCTAssertTrue(app.staticTexts["Current minute volume"].exists)
        XCTAssertTrue(app.staticTexts["Live ticks · A ask / M inside / B bid"].waitForExistence(timeout: 15))
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: app.staticTexts["Time & Sales"])
        gone.isInverted = true
        wait(for: [gone], timeout: 4)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Live AAPL on Ethan"; shot.lifetime = .keepAlways; add(shot)
    }

    private func XCTUnwrapOrSkipChartServer() throws -> String {
        guard let address = ProcessInfo.processInfo.environment["CHART_LAN_URL"], !address.isEmpty else {
            throw XCTSkip("Set TEST_RUNNER_CHART_LAN_URL to run against a deployed server.")
        }
        return address
    }

    private static func sendTapeFixture(request: String, peer: NWConnection) {
        guard let header = request.components(separatedBy: "\r\n").first(where: { $0.lowercased().hasPrefix("sec-websocket-key:") }),
              let key = header.split(separator: ":", maxSplits: 1).last else { peer.cancel(); return }
        let magic = key.trimmingCharacters(in: .whitespaces) + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"
        let accept = Data(Insecure.SHA1.hash(data: Data(magic.utf8))).base64EncodedString()
        var reply = Data("HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: Upgrade\r\nSec-WebSocket-Accept: \(accept)\r\n\r\n".utf8)
        let second = Int64(1796660999) // 2026-12-07 11:29:59 ET
        let millis = [123, 178, 209, 240, 275]
        let classes = ["above","below","ask","bid","mid"]
        let prices = [720.04,719.96,720.02,719.98,720.0]
        let sizes = [100,70,50,5,2]
        let events: [[String:Any]] = millis.indices.map { i in
            ["t":"2026-12-07T16:29:59.\(millis[i])Z","atNS":second*1_000_000_000 + Int64(millis[i])*1_000_000,
             "p":prices[i],"s":sizes[i],"x":"Q","quoteClass":classes[i],"side":i % 2 == 0 ? 1 : -1,"seq":i+1,
             "tradeKey":"Q/\(i)","priceEligible":i != 3,"volumeEligible":true]
        }
        reply.append(wireFrame(["symbol":"SPY","state":"live","prints":events]))
        reply.append(wireFrame(["symbol":"SPY","state":"live","quote":["t":"2026-12-07T16:29:59.5Z","bp":719.99,"bs":300,"ap":720.01,"as":45]]))
        peer.send(content: reply, completion: .contentProcessed { _ in
            peer.receive(minimumIncompleteLength: 1, maximumLength: 4096) { _,_,_,_ in peer.cancel() }
        })
    }

    private static func wireFrame(_ payload: [String: Any]) -> Data {
        let body = try! JSONSerialization.data(withJSONObject: payload)
        var frame = Data([0x81])
        if body.count < 126 { frame.append(UInt8(body.count)) }
        else { frame.append(contentsOf: [126, UInt8(body.count >> 8), UInt8(body.count & 255)]) }
        frame.append(body)
        return frame
    }

    private func fixture() throws -> Data {
        let format = ISO8601DateFormatter()
        let start = try XCTUnwrap(format.date(from: "2026-12-07T14:30:00Z"))
        let now = format.string(from: start.addingTimeInterval(7199))
        let points: [[String: Any]] = (0..<120).map { i in
            let p = 717 + sin(Double(i)/9) * 2 + Double(i)*0.025
            return ["t": format.string(from: start.addingTimeInterval(Double(i)*60)), "o": p, "c": p + sin(Double(i))*0.4, "l": p-0.5, "h": p+0.5, "v": 2200+i%9*233, "anchor": Int(start.timeIntervalSince1970), "av": 718.2, "s9": p-0.18, "s20": p-0.44, "upper": p+0.8, "lower": p-0.8]
        }
        let prints: [[String: Any]] = (0..<13).map { i in
            ["t":format.string(from: start.addingTimeInterval(7199-Double(i))), "p":720+sin(Double(i)), "s":100+i*2, "x":"Q"]
        }
        let seed: [String:Any] = ["through":Int64(start.addingTimeInterval(7199).timeIntervalSince1970)*1_000_000_000,"keys":["Q/old"],
            "firstPriceNS":Int64(start.addingTimeInterval(7140).timeIntervalSince1970)*1_000_000_000,"lastPriceNS":Int64(start.addingTimeInterval(7199).timeIntervalSince1970)*1_000_000_000,
            "eligibleVolume":33090,"eligibleCash":23824800.0,"priorAnchorVolume":1_000_000,"priorAnchorCash":718_230_000.0,
            "start4":"2026-12-07T09:00:00Z","open":format.string(from:start),"close":"2026-12-07T21:00:00Z"]
        return try JSONSerialization.data(withJSONObject: ["candleSeed":seed,"symbol":"SPY","day":"2026-12-07","phase":"regular","feed":"sip","asOf":now,"lastAt":now,"anchor":format.string(from:start),"volumeStart":"2026-12-07T09:00:00Z","previousClose":717,"last":720,"volume":21009002,"minuteVolume":33090,"rangeLast":720,"low":715,"high":721,"points":points,"prints":prints] as [String:Any])
    }
}
