import Foundation

enum Demo {
    static let snapshotTime = Date(timeIntervalSince1970: 1_796_065_500) // Fixed sample session.
    static let breadthDay: BreadthDay? = {
        let b = snapshot.breadth
        guard let bounds = snapshot.breadthSessionBounds, let final = BreadthPoint(b) else { return nil }
        var day = BreadthDay(start: bounds.start, end: bounds.end)
        let minutes = Int(final.at.timeIntervalSince(bounds.start) / 60)
        for i in 0..<minutes {
            let t = Double(i) / Double(minutes)
            let wave = sin(t * 18) * 0.035 + sin(t * 93) * 0.008
            let advances = Int(Double(b.comparedToClose) * (0.42 + 0.2 * t + wave))
            let flat = Int(100 - 25 * t + 8 * sin(t * 22))
            let vwap = Int(Double(b.comparedToVWAP) * (0.47 + 0.18 * t + 1.4 * wave))
            let sample = Breadth(asOf: bounds.start.addingTimeInterval(Double(i * 60)), session: b.session,
                                 universeSize: b.universeSize, advancing: advances,
                                 declining: b.comparedToClose - advances - flat, unchanged: flat,
                                 comparedToClose: b.comparedToClose, aboveVWAP: vwap,
                                 comparedToVWAP: b.comparedToVWAP, aboveVWAPPct: nil, state: "current")
            if let point = BreadthPoint(sample) { _ = day.record(point) }
        }
        _ = day.record(final)
        return day
    }()

    static let snapshot: MarketSnapshot = {
        var equities = [("SPY", 648.32, 0.84), ("QQQ", 589.46, 1.16),
                        ("IWM", 231.08, -0.27), ("DIA", 458.71, 0.41)].map {
            Quote(symbol: $0.0, value: $0.1, asOf: snapshotTime, state: "current", changePct: $0.2)
        }
        var indices = [Quote(symbol: "VIX", value: 19.42, asOf: snapshotTime, state: "current",
                             change5mPct: (19.42/19.71-1)*100, change15mPct: (19.42/20.04-1)*100)]
        indices += [("SPX", 6481.22), ("RUT", 2313.27), ("VIX1D", 12.13), ("VIX9D", 17.82),
                    ("VIX3M", 21.15), ("VVIX", 98.62), ("VXN", 23.41), ("RVX", 24.75),
                    ("SKEW", 139.28)].map { Quote(symbol: $0.0, value: $0.1, asOf: snapshotTime, state: "current") }
        let breadth = Breadth(asOf: snapshotTime, session: "2026-11-30", universeSize: 3000, advancing: 1821,
                              declining: 1032, unchanged: 76, comparedToClose: 2929, aboveVWAP: 1913,
                              comparedToVWAP: 2966, aboveVWAPPct: 100 * 1913.0 / 2966, state: "current")
        let chartOpen = snapshotTime.addingTimeInterval(-275*60)
        var closes: [String: [Double?]] = [:]
        var prior: [String: [Double?]] = [:]
        for i in equities.indices {
            let q = equities[i], price = q.value!, change = q.changePct!
            let base = price / (1 + change / 100)
            equities[i].previousClose = base
            prior[q.symbol] = (0..<210).map { minute in
                let t = Double(minute) / 209
                let wiggle = sin(t*14+Double(i))*0.25 + sin(41*t)*0.08 + sin(126*t)*0.05
                return base * (1 + ((t-1)*0.53 + wiggle*sin(t * .pi)) / 100)
            }
            closes[q.symbol] = (0..<275).map { n in
                let x = Double(n) / 274
                let wave = sin(x * 19 + Double(i)) * 0.13 + sin(x * 97 + Double(i)) * 0.08
                let pct = change * (0.12 + x * 0.88) + wave * sin(x * .pi) + (0.25 - 0.13 * Double(i)) * sin(9*x) * (1-x)
                return base * (1 + pct / 100)
            }
        }
        let spy = equities[0]
        let sectors = [("XLK","Technology",1.64),("XLC","Communication services",1.22),
                       ("XLY","Consumer discretionary",1.04),("XLI","Industrials",0.78),
                       ("XLF","Financials",0.63),("XLV","Health care",0.35),("XLB","Materials",0.14),
                       ("XLP","Consumer staples",-0.08),("XLRE","Real estate",-0.27),
                       ("XLU","Utilities",-0.43),("XLE","Energy",-0.86)].map { symbol,name,pct in
            Quote(symbol: symbol, value: 100 * (1 + pct / 100), asOf: snapshotTime, state: "current",
                  changePct: pct, previousClose: 100, name: name, vsSPY: pct - spy.changePct!)
        }
        var snap = MarketSnapshot(version: 1, generatedAt: snapshotTime, equityFeed: "sip", indexDataset: "DBIX.CORE",
                              equities: equities, indices: indices, breadth: breadth,
                              sources: ["alpaca": Source(status: "ok"), "databento": Source(status: "ok"), "breadth": Source(status: "ok"), "charts": Source(status: "ok"), "sectors": Source(status: "ok")],
                              benchmarkChart: SessionChart(prior: PriorSession(start: chartOpen.addingTimeInterval(-3*86400), end: chartOpen.addingTimeInterval(-3*86400+210*60), closes: prior), start: chartOpen, end: chartOpen.addingTimeInterval(390*60),
                                                           through: snapshotTime, closes: closes),
                              sectors: sectors, sectorBenchmark: spy)
        snap.nasdaqETF = Quote(symbol: "ONEQ", value: 96.50, asOf: snapshotTime, state: "current", changePct: 0.78)
        snap.session=TradingSession(phase:"regular",venue:"regular",feed:"sip",trade_date:"2026-11-30",start:chartOpen,end:chartOpen.addingTimeInterval(390*60),next_open:chartOpen.addingTimeInterval(86400))
        snap.regime=RegimeReading(outcomes:SampleOutcomes(breakouts:SetupCount(hits:2,trials:3),reversions:SetupCount(hits:0,trials:1)),bias:"bullish",breakouts:"favorable",reversion:"unfavorable",quality:"supported",phase:"regular",as_of:snapshotTime,
                                 reasons:["SPY and QQQ are advancing above phase VWAP.","Seven of eleven sectors are up. Stock breadth confirms the move."],
                                 tape:TapeReading(vwap:646.18,price:648.32,phase_low:641.02,minutes:30))
        if let chart = snap.benchmarkChart, let prior = chart.prior {
            let current = (0..<275).map { i -> Double? in 19.42 + sin(Double(i) / 46) * 0.35 }
            let past = (0..<210).map { i -> Double? in 19.8 + cos(Double(i) / 40) * 0.3 }
            snap.vixChart = VIXSessionChart(current: RegularSessionPrices(start: chart.start, end: chart.end, open: 19.42, closes: current),
                                            prior: RegularSessionPrices(start: prior.start, end: prior.end, open: 20.1, closes: past))
        }
        snap.phaseChart=PhasePrices(start:chartOpen,through:snapshotTime,closes:closes["SPY"] ?? [])
        snap.macro=[("UUP",28.12,-0.2),("GLD",320.24,0.38),("USO",68.36,0.45),("TNX",42.83,0)].map {Quote(symbol:$0.0,value:$0.1,asOf:snapshotTime,state:"current",changePct:$0.2)}
        return snap
    }()
}
