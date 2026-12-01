import SwiftUI

struct Overview: View {
    @ObservedObject var feed: MarketFeed

    let showDetail: (String) -> Void

    var body: some View {
        let chart = feed.snapshot?.benchmarkChart
        let items = Array((feed.snapshot?.equities ?? []).prefix(4))
        let ranges = items.flatMap { q in
            (chart?.returns(for:q,priorSession:true) ?? []) + (chart?.returns(for:q) ?? [])
        }
        let extent = chartExtent(ranges.compactMap { $0 }.map(abs).max() ?? 0)
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 24) {
                volatility.frame(maxWidth: .infinity, maxHeight: .infinity)
                breadth.frame(maxWidth: .infinity, maxHeight: .infinity)
            }.frame(height: 397)
            HStack(alignment: .firstTextBaseline) {
                Text("Equity benchmarks").font(.system(size: 38, weight: .semibold))
                Spacer()
                Text("Prior session in white   ·   Open at divider   ·   " + (chart?.timeRange ?? "Current session") + "   ·   ±" + Format.number(extent) + "%")
                    .font(.system(size:23)).foregroundStyle(Ink.muted)
            }.padding(.top, 6)
            HStack(spacing: 18) {
                if !items.isEmpty {
                    ForEach(items) { q in
                        Button { showDetail(q.symbol) } label: { bench(q,chart:chart,extent:extent) }
                            .buttonStyle(ChartCardStyle()).accessibilityLabel(q.symbol + " session chart")
                    }
                } else {
                    Text("Waiting for equity observations").foregroundStyle(Ink.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity).modifier(Surface())
                }
            }.frame(height: 255).focusSection()
        }
    }

    private var volatility: some View {
        let q = feed.snapshot?.vix
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Spot volatility").font(.system(size: 38, weight: .semibold))
                Spacer()
                label("VIX", 26)
            }
            HStack(alignment: .center, spacing: 27) {
                Text(Format.number(q?.value)).font(valueFont(96)).tracking(-4).lineLimit(1)
                Spacer(minLength: 0)
                delta("5 min", q?.change5mPct)
                delta("15 min", q?.change15mPct)
            }
            VIXChart(points: feed.history.points)
            HStack {
                Text("VIX observations · 15 min")
                Spacer()
                if let stale = Format.stale(q?.state, q?.asOf, held: feed.state.holdsOldValues) {
                    Text(stale).foregroundStyle(Ink.amber)
                }
            }.font(.system(size: 22)).foregroundStyle(Ink.muted)
        }.modifier(Surface())
    }

    private func delta(_ duration: String, _ value: Double?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            label(duration, 21)
            Text(Format.pct(value)).font(valueFont(33)).foregroundStyle(Ink.paper)
        }
    }

    private var breadth: some View {
        let b = feed.snapshot?.breadth
        let hasClose = (b?.comparedToClose ?? 0) > 0
        let hasVWAP = (b?.comparedToVWAP ?? 0) > 0
        let pct = hasVWAP ? b?.aboveVWAPPct : nil
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("Market breadth").font(.system(size: 38, weight: .semibold))
                Spacer()
                Image(systemName: "chart.bar.xaxis").font(.system(size: 28)).foregroundStyle(Ink.muted)
            }
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text(Format.pct(pct, 1, signed: false)).font(valueFont(78)).tracking(-4).foregroundStyle(Ink.mint)
                Text("above VWAP").font(.system(size: 31)).foregroundStyle(Ink.paper)
            }
            Text(hasVWAP ? "\(Format.count(b!.aboveVWAP)) of \(Format.count(b!.comparedToVWAP)) eligible stocks" : "Waiting for same-session VWAP")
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
                    Text("\(Format.count(b.comparedToClose)) of \(Format.count(b.universeSize)) compared to close")
                }
                Spacer()
                if let stale = Format.stale(b?.state, b?.asOf, held: feed.state.holdsOldValues) { Text(stale).foregroundStyle(Ink.amber) }
            }.font(.system(size: 22)).foregroundStyle(Ink.muted)
        }.modifier(Surface(inset:26))
    }

    private func tally(_ title: String, _ n: Int?, _ ready: Bool, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 24)).foregroundStyle(Ink.muted)
            Text(ready ? Format.count(n ?? 0) : "—").font(valueFont(39)).foregroundStyle(color)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func bench(_ q: Quote, chart: SessionChart?, extent: Double) -> some View {
        let prior = chart?.returns(for:q,priorSession:true) ?? []
        let today = chart?.returns(for:q) ?? []
        let change = q.value.flatMap { v in q.previousClose.map { v - $0 } }
        let stale = Format.stale(q.state,q.asOf,held:feed.state.holdsOldValues)
        return VStack(alignment:.leading,spacing:6) {
            HStack {
                Text(marketName(q.symbol)).font(.system(size:29,weight:.semibold)).foregroundStyle(Ink.amber).lineLimit(1).minimumScaleFactor(0.75)
                Spacer()
                if marketName(q.symbol) != q.symbol { Text(q.symbol).font(.system(size:22,weight:.bold)).foregroundStyle(Ink.muted) }
            }
            HStack(alignment:.center) {
                Text(Format.number(q.value)).font(valueFont(46)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength:4)
                VStack(alignment:.trailing,spacing:0) {
                    Text(change.map { ($0 > 0 ? "+" : "") + Format.number($0) } ?? "—")
                    Text(Format.pct(q.changePct))
                }.font(valueFont(25)).foregroundStyle(stale == nil ? movement(q.changePct) : Ink.muted)
            }
            if (prior+today).contains(where:{ $0 != nil }) {
                SessionLine(prior:prior,values:today,extent:extent)
            } else {
                Text("Session chart unavailable").font(.system(size:22)).foregroundStyle(Ink.muted).frame(maxHeight:.infinity)
            }
            if let stale { Text(stale).font(.system(size:20)).foregroundStyle(Ink.amber) }
        }.frame(maxWidth:.infinity,maxHeight:.infinity,alignment:.leading).modifier(Surface(inset:23))
    }
}

func marketName(_ symbol: String) -> String {
    ["SPY":"S&P 500 ETF", "QQQ":"Nasdaq-100 ETF", "IWM":"Russell 2000 ETF", "DIA":"Dow Jones ETF",
     "VIX":"30-day S&P volatility", "SPX":"S&P 500 Index", "RUT":"Russell 2000 Index", "VIX1D":"1-day S&P volatility",
     "VIX9D":"9-day S&P volatility", "VIX3M":"3-month S&P volatility", "VVIX":"Volatility of VIX",
     "VXN":"Nasdaq-100 volatility", "RVX":"Russell 2000 volatility", "SKEW":"Cboe SKEW Index"][symbol] ?? symbol
}

struct VIXChart: View {
    let points: [VIXPoint]

    var body: some View {
        let values = points.map(\.value)
        let low = (values.min() ?? 0) - 0.015
        let high = (values.max() ?? 1) + 0.015
        return VStack(spacing: 5) {
            HStack(spacing: 12) {
                ZStack {
                    Canvas { ctx, size in
                        for y in [0.04, 0.50, 0.96] {
                            var grid = Path()
                            grid.move(to: CGPoint(x: 0, y: size.height*y))
                            grid.addLine(to: CGPoint(x: size.width, y: size.height*y))
                            ctx.stroke(grid, with: .color(Ink.border), style: StrokeStyle(lineWidth: 1.3, dash: [4,7]))
                        }
                        guard let latest = points.last else { return }
                        let start = latest.time.addingTimeInterval(-900)
                        var line = Path(), area = Path()
                        var previous: VIXPoint?, last = CGPoint.zero
                        for p in points {
                            let xy = CGPoint(x: size.width * p.time.timeIntervalSince(start)/900,
                                             y: size.height * (1 - (p.value-low)/(high-low)))
                            if previous == nil || p.time.timeIntervalSince(previous!.time) > 60 {
                                if previous != nil {
                                    area.addLine(to: CGPoint(x: last.x, y: size.height)); area.closeSubpath()
                                }
                                line.move(to: xy)
                                area.move(to: CGPoint(x: xy.x, y: size.height)); area.addLine(to: xy)
                            } else { line.addLine(to: xy); area.addLine(to: xy) }
                            previous = p
                            last = xy
                        }
                        area.addLine(to: CGPoint(x: last.x, y: size.height)); area.closeSubpath()
                        ctx.fill(area, with: .linearGradient(Gradient(colors: [Ink.mint.opacity(0.23), Ink.mint.opacity(0.01)]),
                                                             startPoint: .zero, endPoint: CGPoint(x: 0,y: size.height)))
                        ctx.stroke(line, with: .color(Ink.mint), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                        ctx.fill(Path(ellipseIn: CGRect(x: last.x-5,y: last.y-5,width: 10,height: 10)), with: .color(Ink.mint))
                    }
                    if points.count < 2 {
                        Text(points.isEmpty ? "Waiting for VIX observations" : "Collecting chart history")
                            .font(.system(size: 23)).foregroundStyle(Ink.muted).padding(8).background(Ink.panel)
                    }
                }
                if !points.isEmpty {
                    VStack(alignment: .trailing) {
                        Text(Format.number(high)); Spacer(); Text(Format.number(low))
                    }.font(valueFont(20)).foregroundStyle(Ink.muted)
                }
            }
            if let end = points.last?.time {
                HStack {
                    Text(Format.time(end.addingTimeInterval(-900))); Spacer(); Text(Format.time(end) + " ET")
                }.font(valueFont(19)).foregroundStyle(Ink.muted)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .ignore).accessibilityLabel("Recent spot VIX chart, \(points.count) observations")
    }
}
