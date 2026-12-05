import SwiftUI

struct Overview: View {
    @ObservedObject var feed: MarketFeed
    let showDetail: (String) -> Void

    var body: some View {
        let snapshot = feed.snapshot
        let items = Array((snapshot?.equities ?? []).prefix(4))
        let history = items.first.flatMap { snapshot?.benchmarkHistory($0) }
        VStack(alignment: .leading, spacing: 10) {
            MarketBreadthCard(feed: feed).frame(height: 271)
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
                            .buttonStyle(ChartCardStyle()).frame(height: 203).accessibilityLabel(q.symbol + " session chart")
                    }
                }.focusSection()
            } else {
                Text("Waiting for equity observations").foregroundStyle(Ink.muted)
                    .frame(maxWidth: .infinity, maxHeight: .infinity).modifier(Surface())
            }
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
                Text(note).font(valueFont(22)).foregroundStyle(reading.stale ? Ink.amber : Ink.muted).lineLimit(1).minimumScaleFactor(0.8)
            }
            SessionLine(history: history)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).modifier(Surface(inset: 14))
    }
}

struct SpotVolatilityCard: View {
    @ObservedObject var feed: MarketFeed

    var body: some View {
        let snapshot = feed.snapshot
        let q = snapshot?.vix
        let history = snapshot?.volatilityHistory(feed.vixChart)
        let closed = snapshot?.showsRegularClose == true
        let note = closed ? snapshot?.laterQuote(q, close: history?.session.end) : Format.stale(q?.state, q?.asOf, held: feed.state.holdsOldValues)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Spot volatility").font(.system(size: 38, weight: .semibold))
                Spacer()
                label(closed ? "VIX close" : "VIX", 22)
            }
            HStack(alignment: .firstTextBaseline, spacing: 15) {
                Text(Format.number(closed ? history?.session.closingValue : q?.value))
                    .font(valueFont(62)).tracking(-2)
                Spacer(minLength: 0)
                if !closed {
                    delta("5 min", q?.change5mPct)
                    delta("15 min", q?.change15mPct)
                }
            }
            SessionLine(history: history)
            if let history {
                Text(Format.clockDate(history.session.start) + " · Open " + Format.number(history.session.open))
                    .font(valueFont(22)).foregroundStyle(Ink.muted)
            }
            if let note {
                Text(note).font(.system(size: 21)).foregroundStyle(closed ? Ink.muted : Ink.amber)
            } else if history != nil {
                Text("Prior in white · Green above open").font(.system(size: 21)).foregroundStyle(Ink.muted)
            }
        }.modifier(Surface(inset: 22))
    }

    private func delta(_ title: String, _ value: Double?) -> some View {
        VStack(alignment: .trailing, spacing: 3) {
            label(title, 19)
            Text(Format.pct(value)).font(valueFont(24))
        }
    }
}

struct MarketBreadthCard: View {
    @ObservedObject var feed: MarketFeed
    @State private var showsPrior = false

    var body: some View {
        let frame = feed.snapshot
        let current = feed.breadthDay.flatMap { day in
            frame?.breadthSessionBounds?.end == day.end ||
                (frame?.showsRegularClose == true && frame?.session?.last_close == day.end) ? day : nil
        }
        let prior = feed.priorBreadthDay.flatMap { day in current.map { day.end < $0.start } == true ? day : nil }
        let viewingPrior = showsPrior && prior != nil
        let day = viewingPrior ? prior : current
        let plotted = day?.plotPoints ?? []
        let b = viewingPrior ? nil : frame?.overviewBreadth
        let latest = b.flatMap(BreadthPoint.init) ?? plotted.last?.point
        let scale = BreadthScale(points: plotted.map(\.point))
        let hasEstimates = plotted.contains(where: \.estimated)
        let observed = plotted.contains { !$0.estimated }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 16) {
                Text(viewingPrior ? "Prior session breadth" : frame?.showsRegularClose == true ? "Last session breadth" : "Market breadth")
                    .font(.system(size: 37, weight: .semibold)).foregroundStyle(Ink.paper)
                Spacer()
                if prior != nil {
                    Button(viewingPrior ? "Latest day" : "Prior day") { showsPrior.toggle() }
                        .buttonStyle(ChartCardStyle()).font(.system(size: 24, weight: .semibold))
                        .padding(.horizontal, 12).background(Ink.border, in: Capsule())
                        .accessibilityLabel(viewingPrior ? "Show latest breadth session" : "Show prior breadth session")
                }
                if let size = b?.universeSize ?? day?.universeSize, let latest {
                    Text(Format.count(latest.comparedToClose) + " / " + Format.count(size) + " stocks")
                }
                if let at = latest?.at {
                    if viewingPrior || frame?.showsRegularClose == true { Text(Format.when(at)) }
                    else {
                        Text(Format.stale(b?.state, at, held: feed.state.holdsOldValues) ?? Format.clockTime(at) + " ET")
                    }
                }
            }.font(.system(size: 23)).foregroundStyle(Ink.muted)
            HStack(spacing: 18) {
                ForEach(BreadthMetric.allCases, id: \.self) { metric in
                    let share = latest.flatMap(metric.share)
                    let count = share == nil ? nil : latest.map(metric.count)
                    let percentage = Format.pct(share.map { 100 * $0 }, 1, signed: false)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(metric.rawValue).font(.system(size: 28, weight: .semibold))
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(metric == .vwap ? percentage : count.map(Format.count) ?? "—")
                                .font(valueFont(39)).foregroundStyle(metric.tint)
                            if let count {
                                Text(metric == .vwap ? Format.count(count) + "/" + Format.count(latest?.comparedToVWAP ?? 0) : percentage)
                                    .font(valueFont(20)).foregroundStyle(Ink.muted).lineLimit(1).minimumScaleFactor(0.85)
                            }
                        }
                        BreadthTrace(metric: metric, day: day, samples: plotted, range: scale.range(for: metric))
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                if let day {
                    Text("Each chart  " + Format.time(day.start) + " – " + Format.time(day.end) + " ET")
                    Spacer()
                    if plotted.count < 2 {
                        Text(plotted.isEmpty ? "Waiting for session readings" : "One recorded reading")
                    } else {
                        Text(hasEstimates ? (observed ? "1-min live · 5-min estimates" : "5-min bar estimates") : "1-min observations")
                    }
                }
                Text("·  % of eligible stocks  ·  Dashed 50%").foregroundStyle(Ink.muted)
            }.font(.system(size: 22)).foregroundStyle(Ink.muted)
        }.modifier(Surface(inset: 16))
    }
}

private extension BreadthMetric {
    var tint: Color {
        switch self {
        case .vwap: return Color(red: 0.52, green: 0.79, blue: 1.0)
        case .advancing: return Ink.mint
        case .declining: return Ink.coral
        case .unchanged: return Ink.paper
        }
    }
}

private struct BreadthTrace: View {
    let metric: BreadthMetric
    let day: BreadthDay?
    let samples: [BreadthDay.PlotPoint]
    let range: ClosedRange<Double>

    var body: some View {
        HStack(spacing: 6) {
            VStack(alignment: .trailing, spacing: 0) {
                Text(label(range.upperBound))
                Spacer(minLength: 0)
                Text(label(range.lowerBound))
            }.font(valueFont(19)).foregroundStyle(Ink.muted).fixedSize(horizontal: true, vertical: false)
            Canvas { ctx, size in
                let pad: CGFloat = 3
                let height = max(1, size.height - 2 * pad)
                let width = max(1, size.width - 2 * pad)
                func y(_ v: Double) -> CGFloat {
                    pad + height * CGFloat((range.upperBound - v) / (range.upperBound - range.lowerBound))
                }
                for level in [range.lowerBound, range.upperBound, 0.5] where range.contains(level) {
                    var rule = Path()
                    rule.move(to: CGPoint(x: pad, y: y(level)))
                    rule.addLine(to: CGPoint(x: width + pad, y: y(level)))
                    ctx.stroke(rule, with: .color(level == 0.5 ? Ink.muted : Ink.border),
                               style: StrokeStyle(lineWidth: 1.4, dash: level == 0.5 ? [5, 5] : []))
                }
                guard let day, day.end > day.start else { return }
                var path = Path()
                var last: BreadthDay.PlotPoint?
                var tip: CGPoint?
                for sample in samples {
                    let point = sample.point
                    guard let value = metric.share(point) else { last = nil; continue }
                    let x = point.at.timeIntervalSince(day.start) / day.end.timeIntervalSince(day.start)
                    let position = CGPoint(x: pad + width * CGFloat(x), y: y(value))
                    if let last, last.estimated == sample.estimated,
                       sample.estimated ? point.at.timeIntervalSince(last.point.at) == 300 : day.connects(last.point.at, point.at) {
                        path.addLine(to: position)
                    }
                    else {
                        path.move(to: position)
                        ctx.fill(Path(ellipseIn: CGRect(x: position.x - 2, y: position.y - 2, width: 4, height: 4)),
                                 with: .color(metric.tint))
                    }
                    last = sample
                    tip = position
                }
                ctx.stroke(path, with: .color(metric.tint), style: StrokeStyle(lineWidth: 3.5, lineCap: .round, lineJoin: .round))
                if let tip {
                    ctx.fill(Path(ellipseIn: CGRect(x: tip.x - 3, y: tip.y - 3, width: 6, height: 6)), with: .color(metric.tint))
                }
            }
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel(metric.rawValue + " session chart")
            .accessibilityValue(accessibleTrend)
    }

    private func label(_ value: Double) -> String { String(Int((value * 100).rounded())) + "%" }
    private var accessibleTrend: String {
        let values = samples.compactMap { metric.share($0.point) }
        guard let first = values.first, let last = values.last else { return "No observations" }
        return "First " + label(first) + ", latest " + label(last)
    }
}

func marketName(_ symbol: String) -> String {
    ["SPY":"S&P 500 ETF", "QQQ":"Nasdaq-100 ETF", "IWM":"Russell 2000 ETF", "DIA":"Dow Jones ETF",
     "VIX":"30-day S&P volatility", "SPX":"S&P 500 Index", "RUT":"Russell 2000 Index", "VIX1D":"1-day S&P volatility",
     "VIX9D":"9-day S&P volatility", "VIX3M":"3-month S&P volatility", "VVIX":"Volatility of VIX",
     "VXN":"Nasdaq-100 volatility", "RVX":"Russell 2000 volatility", "SKEW":"Cboe SKEW Index"][symbol] ?? symbol
}
