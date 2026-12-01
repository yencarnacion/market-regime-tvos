import SwiftUI

struct SessionLine: View {
    let prior, values: [Double?]
    let extent: Double

    var expanded = false

    var body: some View {
        Canvas { ctx, size in
            let pad: CGFloat = 4
            let height = max(1, size.height - 2*pad)
            let width = max(1, size.width - 2*pad)
            let mid = size.height / 2
            func y(_ pct: Double) -> CGFloat { mid - CGFloat(pct / extent) * height / 2 }
            func rule(_ y: CGFloat, _ lineColor: Color, dashed: Bool) {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y)); line.addLine(to: CGPoint(x: size.width, y: y))
                ctx.stroke(line, with: .color(lineColor), style: StrokeStyle(lineWidth: 1.6, dash: dashed ? [6,5] : []))
            }
            if expanded {
                rule(y(extent), Ink.border, dashed: false)
                rule(y(-extent), Ink.border, dashed: false)
            }
            rule(mid, Ink.muted.opacity(0.7), dashed: true)
            let total = max(1, prior.count + values.count)
            func x(_ minute: Int) -> CGFloat { pad + width * CGFloat(minute) / CGFloat(total) }
            let divider = x(prior.count)
            if !prior.isEmpty {
                var opening = Path()
                opening.move(to: CGPoint(x:divider,y:0)); opening.addLine(to:CGPoint(x:divider,y:size.height))
                ctx.stroke(opening,with:.color(Ink.paper.opacity(0.85)),style:StrokeStyle(lineWidth:2,dash:[3,4]))
            }
            var white = Path(), up = Path(), down = Path()
            func segment(_ a: CGPoint, _ b: CGPoint, above: Bool) {
                if above { up.move(to:a); up.addLine(to:b) }
                else { down.move(to:a); down.addLine(to:b) }
            }
            func trace(_ series: [Double?], offset: Int, historical: Bool) {
                var last: (point:CGPoint, value:Double)?
                for (i, sample) in series.enumerated() {
                    guard let v = sample else { last = nil; continue }
                    let p = CGPoint(x:x(offset+i+1),y:y(v))
                    if let last {
                        if historical { white.move(to:last.point); white.addLine(to:p) }
                        else if (last.value >= 0) == (v >= 0) { segment(last.point,p,above:v >= 0) }
                        else {
                            let fraction = -last.value / (v-last.value)
                            let crossing = CGPoint(x:last.point.x+(p.x-last.point.x)*fraction,y:mid)
                            segment(last.point,crossing,above:last.value >= 0)
                            segment(crossing,p,above:v >= 0)
                        }
                    } else {
                        ctx.fill(Path(ellipseIn:dot(p,1.8)),with:.color(historical ? Ink.paper : (v >= 0 ? Ink.mint : Ink.coral)))
                    }
                    last = (p,v)
                }
                if let last, !historical {
                    ctx.fill(Path(ellipseIn: dot(last.point,expanded ? 5 : 3)),with:.color(last.value >= 0 ? Ink.mint : Ink.coral))
                }
            }
            trace(prior,offset:0,historical:true)
            trace(values,offset:prior.count,historical:false)
            let stroke = StrokeStyle(lineWidth: expanded ? 4 : 3.6,lineCap:.round,lineJoin:.round)
            ctx.stroke(white,with:.color(Ink.paper),style:stroke)
            ctx.stroke(up,with:.color(Ink.mint),style:stroke)
            ctx.stroke(down,with:.color(Ink.coral),style:stroke)
        }.accessibilityHidden(true)
    }
    private func dot(_ p: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x:p.x-r,y:p.y-r,width:2*r,height:2*r) }
}

struct ChartCardStyle: ButtonStyle {
    @Environment(\.isFocused) private var focused
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay { RoundedRectangle(cornerRadius:22).strokeBorder(focused ? Ink.paper : .clear,lineWidth:4) }
            .opacity(configuration.isPressed ? 0.85 : 1)
    }
}

struct BenchmarkDetail: View {
    let quote: Quote
    let chart: SessionChart?
    let held: Bool
    let back: () -> Void
    @FocusState private var backFocused: Bool
    var body: some View {
        let values = chart?.returns(for: quote) ?? []
        let prior = chart?.returns(for: quote, priorSession:true) ?? []
        let extent = chartExtent((prior + values).compactMap { $0 }.map(abs).max() ?? 0)
        VStack(alignment:.leading,spacing:18) {
            HStack(alignment:.firstTextBaseline,spacing:20) {
                Text(quote.symbol).font(.system(size:52,weight:.bold))
                Text(marketName(quote.symbol)).font(.system(size:36)).foregroundStyle(Ink.muted)
                Spacer()
                Button("Back to overview",action:back).buttonStyle(RemoteStyle()).focused($backFocused)
            }
            VStack(alignment:.leading,spacing:12) {
                HStack(alignment:.firstTextBaseline,spacing:22) {
                    Text(Format.number(quote.value)).font(valueFont(76))
                    if let price = quote.value, let close = quote.previousClose {
                        Text((price > close ? "+" : "") + Format.number(price-close))
                            .font(valueFont(42)).foregroundStyle(movement(quote.changePct))
                    }
                    Text(Format.pct(quote.changePct)).font(valueFont(42)).foregroundStyle(movement(quote.changePct))
                    Spacer()
                    Text(Format.stale(quote.state,quote.asOf,held:held) ?? quote.asOf.map(Format.when) ?? "Waiting for quote")
                        .foregroundStyle(Ink.muted).font(.system(size:26))
                }
                Text("Previous session in white  ·  Opening bell at dotted divider  ·  Prior close " + Format.number(chart?.baseline(quote)))
                    .font(.system(size:26)).foregroundStyle(Ink.muted)
                HStack(spacing:16) {
                    ZStack {
                        SessionLine(prior:prior,values:values,extent:extent,expanded:true)
                        if !(prior+values).contains(where: { $0 != nil }) { Text("Waiting for session bars").foregroundStyle(Ink.muted) }
                    }
                    VStack(alignment:.trailing) {
                        Text(Format.pct(extent)); Spacer(); Text("0.00%"); Spacer(); Text(Format.pct(-extent))
                    }.font(valueFont(24)).foregroundStyle(Ink.muted)
                }.frame(height:350).padding(.top,18)
                if let chart, chart.through > chart.start {
                    HStack {
                        if let prior = chart.prior { Text(Format.when(prior.start)) }
                        Spacer()
                        Text("Current session   " + chart.timeRange)
                    }.font(valueFont(25)).foregroundStyle(Ink.muted).padding(.trailing,100)
                }
            }.modifier(Surface())
        }.onAppear { backFocused = true }
            .onExitCommand(perform: back)
    }
}
