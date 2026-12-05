import SwiftUI

struct PriceScale {
    let low, high: Double

    init?(_ history: RegularHistory) {
        let prices = ((history.prior?.closes ?? []) + history.session.closes + [history.priorReportedClose, history.reportedClose]).compactMap { $0 }.filter(\.isFinite)
        guard let minPrice = prices.min(), let maxPrice = prices.max() else { return nil }
        // Keep a flat tape flat and keep adjacent cent labels distinguishable.
        let middle = (minPrice + maxPrice) / 2
        low = min(minPrice, middle - 0.01)
        high = max(maxPrice, middle + 0.01)
    }
}

struct SessionLine: View {
    let history: RegularHistory?
    var compact = false
    var expanded = false

    var body: some View {
        if let history, let scale = PriceScale(history) {
            HStack(spacing: 7) {
                plot(history, scale)
                if !compact {
                    VStack(alignment: .trailing, spacing: 0) {
                        Text(Format.number(scale.high))
                        Spacer(minLength: 0)
                        Text(Format.number(scale.low))
                    }.font(valueFont(expanded ? 29 : 21)).foregroundStyle(Ink.muted).fixedSize(horizontal: true, vertical: false)
                }
            }.accessibilityElement(children: .ignore)
                .accessibilityLabel("Regular-session chart, range " + Format.number(scale.low) + " to " + Format.number(scale.high))
        } else {
            Text(compact ? "No history" : "Waiting for regular-session bars")
                .font(.system(size: compact ? 17 : 23)).foregroundStyle(Ink.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func plot(_ history: RegularHistory, _ scale: PriceScale) -> some View {
        Canvas { ctx, size in
            let pad: CGFloat = expanded ? 6 : 4
            let width = max(1, size.width - 2 * pad)
            let height = max(1, size.height - 2 * pad)
            let prior = history.plotValues(history.prior, close: history.priorReportedClose)
            let values = history.plotValues(history.session, close: history.reportedClose)
            let total = max(1, prior.count + values.count - 1)
            func x(_ minute: Int) -> CGFloat { pad + width * CGFloat(minute) / CGFloat(total) }
            func y(_ price: Double) -> CGFloat { pad + height * CGFloat((scale.high - price) / (scale.high - scale.low)) }
            func rule(_ a: CGPoint, _ b: CGPoint, _ color: Color, dash: [CGFloat]) {
                var path = Path()
                path.move(to: a); path.addLine(to: b)
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 1.6, dash: dash))
            }
            if let ref = history.reference, (scale.low...scale.high).contains(ref) {
                rule(CGPoint(x: pad, y: y(ref)), CGPoint(x: size.width - pad, y: y(ref)), Ink.muted.opacity(0.68), dash: [6,5])
            }
            if !prior.isEmpty && !values.isEmpty {
                let at = (x(prior.count - 1) + x(prior.count)) / 2
                rule(CGPoint(x: at, y: 0), CGPoint(x: at, y: size.height), Ink.paper.opacity(0.8), dash: [3,4])
            }
            var white = Path(), up = Path(), down = Path()
            func segment(_ a: CGPoint, _ b: CGPoint, above: Bool) {
                if above { up.move(to: a); up.addLine(to: b) }
                else { down.move(to: a); down.addLine(to: b) }
            }
            func dot(_ p: CGPoint, _ r: CGFloat, _ color: Color) {
                ctx.fill(Path(ellipseIn: CGRect(x: p.x-r, y: p.y-r, width: 2*r, height: 2*r)), with: .color(color))
            }
            func trace(_ series: [Double?], offset: Int, reference: Double?, markEnd: Bool) {
                var last: (point: CGPoint, value: Double)?
                for (i, sample) in series.enumerated() {
                    guard let v = sample, v.isFinite else { last = nil; continue }
                    let p = CGPoint(x: x(offset+i), y: y(v))
                    let color = reference.map { v >= $0 ? Ink.mint : Ink.coral } ?? Ink.paper
                    if let last {
                        if let ref = reference {
                            if (last.value >= ref) == (v >= ref) { segment(last.point, p, above: v >= ref) }
                            else {
                                let fraction = (ref-last.value) / (v-last.value)
                                let crossing = CGPoint(x: last.point.x+(p.x-last.point.x)*fraction, y: y(ref))
                                segment(last.point, crossing, above: last.value >= ref)
                                segment(crossing, p, above: v >= ref)
                            }
                        } else { white.move(to: last.point); white.addLine(to: p) }
                    } else { dot(p, 1.8, color) }
                    if markEnd && i == series.count-1 { dot(p, expanded ? 5 : 3.6, color) }
                    last = (p,v)
                }
            }
            trace(prior, offset: 0, reference: nil, markEnd: false)
            trace(values, offset: prior.count, reference: history.reference, markEnd: true)
            let stroke = StrokeStyle(lineWidth: expanded ? 4 : 3.3, lineCap: .round, lineJoin: .round)
            ctx.stroke(white, with: .color(Ink.paper), style: stroke)
            ctx.stroke(up, with: .color(Ink.mint), style: stroke)
            ctx.stroke(down, with: .color(Ink.coral), style: stroke)
        }
    }
}

struct ChartCardStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay { RoundedRectangle(cornerRadius:22).strokeBorder(focused ? Ink.paper : .clear,lineWidth:4) }
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

struct BenchmarkReading {
    let price, change, percent: Double?
    let note: String?
    let stale: Bool

    init(_ quote: Quote, history: RegularHistory?, snapshot: MarketSnapshot, held: Bool) {
        if snapshot.showsRegularClose {
            let end = history?.session.end ?? snapshot.session?.last_close
            let close = end.flatMap { snapshot.reportedClose(for: quote, at: $0) }
            price = close ?? history?.session.closingValue
            let later = snapshot.overnightQuote(quote, held: held) ?? snapshot.laterQuote(quote, close: end)
            if close == nil {
                let label = price == nil ? "Close unavailable" : "Final minute"
                note = [label, later].compactMap { $0 }.joined(separator: "  ·  ")
            } else { note = later }
            stale = false
        } else {
            price = quote.value
            note = Format.stale(quote.state, quote.asOf, held: held)
            stale = note != nil
        }
        let base = history?.reference ?? (snapshot.showsRegularClose ? nil : quote.previousClose)
        if let price, let base, base > 0 {
            change = price - base
            percent = (price - base) / base * 100
        } else {
            change = nil
            percent = snapshot.showsRegularClose ? nil : quote.changePct
        }
    }

    var signedChange: String {
        change.map { ($0 > 0 ? "+" : "") + Format.number($0) } ?? "—"
    }
}

struct BenchmarkDetail: View {
    let quote: Quote
    let snapshot: MarketSnapshot
    let held: Bool
    let back: () -> Void
    @FocusState private var backFocused: Bool

    var body: some View {
        let history = snapshot.benchmarkHistory(quote)
        let reading = BenchmarkReading(quote, history: history, snapshot: snapshot, held: held)
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline, spacing: 20) {
                Text(quote.symbol).font(.system(size: 52, weight: .bold))
                Text(marketName(quote.symbol)).font(.system(size: 36)).foregroundStyle(Ink.muted)
                Spacer()
                Button("Back to overview", action: back).buttonStyle(RemoteStyle()).focused($backFocused)
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline, spacing: 22) {
                    if snapshot.showsRegularClose { label("Close") }
                    Text(Format.number(reading.price)).font(valueFont(76))
                    Text(reading.signedChange).font(valueFont(42)).foregroundStyle(movement(reading.percent))
                    Text(Format.pct(reading.percent)).font(valueFont(42)).foregroundStyle(movement(reading.percent))
                    Spacer()
                    if let note = reading.note ?? quote.asOf.map(Format.when), !snapshot.showsRegularClose || reading.note != nil {
                        Text(note).foregroundStyle(Ink.muted).font(.system(size: 26))
                    }
                }
                if snapshot.overnightQuote(quote, held: held) != nil,
                   let trade = snapshot.laterQuote(quote, close: snapshot.session?.last_close) {
                    Text(trade).font(valueFont(25)).foregroundStyle(Ink.muted)
                }
                Text("Prior session in white  ·  Dotted line at prior close " + Format.number(history?.reference))
                    .font(.system(size: 26)).foregroundStyle(Ink.muted)
                SessionLine(history: history, expanded: true).frame(height: 420)
                if let history {
                    HStack {
                        if let prior = history.prior { Text(Format.clockDate(prior.start)) }
                        Spacer()
                        Text(Format.clockDate(history.session.start) + "   " + history.timeRange(completed: snapshot.showsRegularClose))
                    }.font(valueFont(25)).foregroundStyle(Ink.muted)
                }
            }.modifier(Surface())
        }.onAppear { backFocused = true }
            .onExitCommand(perform: back)
    }
}
