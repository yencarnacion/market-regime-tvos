import SwiftUI

struct Overview: View {
    @ObservedObject var feed: MarketFeed
    let showDetail: (String) -> Void

    var body: some View {
        let snapshot = feed.snapshot
        let items = Array((snapshot?.equities ?? []).prefix(4))
        let history = items.first.flatMap { snapshot?.benchmarkHistory($0) }
        VStack(alignment: .leading, spacing: 10) {
            volatility.frame(height: 259)
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text("Equity benchmarks").font(.system(size: 38, weight: .semibold))
                Spacer(minLength: 0)
                if let history {
                    Text((snapshot?.showsRegularClose == true ? "Regular close" : "Prior in white") + "  ·  " +
                         Format.clockDate(history.session.start) + "  ·  " + history.timeRange(completed: snapshot?.showsRegularClose == true))
                        .font(.system(size: 24)).foregroundStyle(Ink.muted).lineLimit(1).minimumScaleFactor(0.85)
                } else if snapshot?.showsRegularClose == true {
                    Text("Last regular close").font(.system(size: 24)).foregroundStyle(Ink.muted)
                }
            }
            if let snapshot, !items.isEmpty {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 10) {
                    ForEach(items) { q in
                        Button { showDetail(q.symbol) } label: { bench(q, snapshot: snapshot) }
                            .buttonStyle(ChartCardStyle()).frame(height: 209).accessibilityLabel(q.symbol + " session chart")
                    }
                }.focusSection()
            } else {
                Text("Waiting for equity observations").foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).modifier(Surface())
            }
        }
    }

    private var volatility: some View {
        let snapshot = feed.snapshot
        let q = snapshot?.vix
        let history = snapshot?.volatilityHistory(feed.vixChart)
        let closed = snapshot?.showsRegularClose == true
        let note = closed ? snapshot?.laterQuote(q, close: history?.session.end) : Format.stale(q?.state, q?.asOf, held: feed.state.holdsOldValues)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 19) {
                Text("Spot volatility").font(.system(size: 38, weight: .semibold))
                label(closed ? "VIX close" : "VIX", 23)
                Text(Format.number(closed ? history?.session.closingValue : q?.value)).font(valueFont(58)).tracking(-2)
                Spacer(minLength: 0)
                if !closed {
                    delta("5 min", q?.change5mPct)
                    delta("15 min", q?.change15mPct)
                }
                if closed, let note { Text(note).font(valueFont(25)).foregroundStyle(Ink.muted) }
            }
            SessionLine(history: history)
            HStack {
                if let history {
                    Text(Format.clockDate(history.session.start) + "  ·  " +
                         (closed ? Format.time(history.session.end) + " ET close  ·  " : "") +
                         "Open " + Format.number(history.session.open))
                }
                Spacer(minLength: 0)
                if !closed, let note { Text(note).foregroundStyle(Ink.amber) }
                else if history?.session.open != nil { Text("Prior in white  ·  Green above open  ·  Red below") }
            }.font(.system(size: 22)).foregroundStyle(Ink.muted).lineLimit(1)
        }.modifier(Surface(inset: 16))
    }

    private func delta(_ duration: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            label(duration, 21)
            Text(Format.pct(value)).font(valueFont(30)).foregroundStyle(Ink.paper)
        }
    }

    private func bench(_ q: Quote, snapshot: MarketSnapshot) -> some View {
        let history = snapshot.benchmarkHistory(q)
        let reading = BenchmarkReading(q, history: history, snapshot: snapshot, held: feed.state.holdsOldValues)
        return VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(marketName(q.symbol)).font(.system(size: 27, weight: .semibold)).foregroundStyle(Ink.amber)
                    Text(q.symbol).font(.system(size: 21, weight: .bold)).foregroundStyle(Ink.muted)
                }.lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                Text(Format.number(reading.price)).font(valueFont(45)).lineLimit(1).minimumScaleFactor(0.8)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(reading.signedChange)
                    Text(Format.pct(reading.percent))
                }.font(valueFont(24)).foregroundStyle(reading.stale ? Ink.muted : movement(reading.percent))
            }
            if let note = reading.note {
                Text(note).font(valueFont(22)).foregroundStyle(reading.stale ? Ink.amber : Ink.muted).lineLimit(1)
            }
            SessionLine(history: history)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).modifier(Surface(inset: 14))
    }
}

struct MarketBreadthCard: View {
    @ObservedObject var feed: MarketFeed

    var body: some View {
        let b = feed.snapshot?.overviewBreadth
        let lastSession = feed.snapshot?.showsRegularClose == true
        let hasClose = (b?.comparedToClose ?? 0) > 0
        let hasVWAP = (b?.comparedToVWAP ?? 0) > 0
        let pct = hasVWAP ? b?.aboveVWAPPct : nil
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(lastSession ? "Last session breadth" : "Market breadth").font(.system(size: 38, weight: .semibold))
                Spacer()
                Image(systemName: "chart.bar.xaxis").font(.system(size: 28)).foregroundStyle(Ink.muted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(Format.pct(pct, 1, signed: false)).font(valueFont(78)).tracking(-4).foregroundStyle(Ink.mint)
                Text("above VWAP").font(.system(size: 31)).foregroundStyle(Ink.paper)
            }
            Text(hasVWAP ? "\(Format.count(b!.aboveVWAP)) of \(Format.count(b!.comparedToVWAP)) eligible stocks" : (lastSession ? "No saved regular-session VWAP" : "Waiting for same-session VWAP"))
                .font(.system(size: 25)).foregroundStyle(Ink.muted)
            Rectangle().fill(Ink.border).frame(height: 1.5).padding(.vertical, 4)
            HStack(spacing: 14) {
                tally("Advancing", b?.advancing, hasClose, Ink.mint)
                tally("Declining", b?.declining, hasClose, Ink.coral)
                tally("Unchanged", b?.unchanged, hasClose, Ink.muted)
            }
            GeometryReader { g in
                HStack(spacing: 0) {
                    if hasClose, let b {
                        Rectangle().fill(Ink.mint).frame(width: g.size.width * CGFloat(b.advancing) / CGFloat(b.comparedToClose))
                        Rectangle().fill(Ink.coral).frame(width: g.size.width * CGFloat(b.declining) / CGFloat(b.comparedToClose))
                    }
                    Rectangle().fill(Ink.muted.opacity(hasClose ? 0.6 : 0.18))
                }.clipShape(Capsule())
            }.frame(height: 9)
            Spacer(minLength: 0)
            HStack {
                if let b, b.universeSize > 0 {
                    Text("\(Format.count(b.comparedToClose)) / \(Format.count(b.universeSize)) stocks")
                }
                Spacer()
                if lastSession, let at = b?.asOf { Text(Format.when(at)).font(valueFont(20)) }
                else if let stale = Format.stale(b?.state, b?.asOf, held: feed.state.holdsOldValues) { Text(stale).foregroundStyle(Ink.amber) }
                else if let at = b?.asOf { Text(Format.clockTime(at) + " ET").font(valueFont(19)) }
            }.font(.system(size: 22)).foregroundStyle(Ink.muted)
        }.modifier(Surface(inset:26))
    }

    private func tally(_ title: String, _ n: Int?, _ ready: Bool, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 24)).foregroundStyle(Ink.muted)
            Text(ready ? Format.count(n ?? 0) : "—").font(valueFont(39)).foregroundStyle(color)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

}

func marketName(_ symbol: String) -> String {
    ["SPY":"S&P 500 ETF", "QQQ":"Nasdaq-100 ETF", "IWM":"Russell 2000 ETF", "DIA":"Dow Jones ETF",
     "VIX":"30-day S&P volatility", "SPX":"S&P 500 Index", "RUT":"Russell 2000 Index", "VIX1D":"1-day S&P volatility",
     "VIX9D":"9-day S&P volatility", "VIX3M":"3-month S&P volatility", "VVIX":"Volatility of VIX",
     "VXN":"Nasdaq-100 volatility", "RVX":"Russell 2000 volatility", "SKEW":"Cboe SKEW Index"][symbol] ?? symbol
}
