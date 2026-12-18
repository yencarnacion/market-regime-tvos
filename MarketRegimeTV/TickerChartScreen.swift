import SwiftUI

private func tickerPrice(_ value: Double?) -> String {
    Format.number(value, (value ?? 1) < 1 ? 4 : 2)
}

enum StudyColor {
    static let bullWick = Color(red: 1, green: 0.95, blue: 0.23)
    static let bearWick = Color(red: 0.72, green: 0.48, blue: 1)
    static let fast = Color(red: 1, green: 0.42, blue: 0.44)
    static let slow = Color(red: 0.35, green: 0.70, blue: 1)
    static let vwap = Color(red: 1, green: 0.86, blue: 0.25)
    static let up = Color(red: 0.29, green: 0.87, blue: 0.81)
    static let down = Color(red: 1, green: 0.62, blue: 0.32)
}

struct TickerChartScreen<Footer: View>: View {
    let address: String
    let footer: (TickerFrame?) -> Footer
    @Environment(\.scenePhase) private var phase
    @AppStorage("chartTicker") private var ticker = "SPY"
    @AppStorage("chartMinutes") private var minutes = 60
    @StateObject private var model = TickerChartFeed()
    @State private var editing = false
    @State private var draft = ""
    @State private var inputError = ""

    private var frame: TickerFrame? {
        model.frame?.symbol == ticker ? model.frame : nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 18) {
                Button { draft = ticker; inputError = ""; editing = true } label: {
                    Label(ticker, systemImage: "magnifyingglass")
                }.buttonStyle(RemoteStyle()).accessibilityLabel("Change ticker")
                Text(tickerPrice(frame?.last)).font(valueFont(48))
                Text(Format.pct(frame?.change)).font(valueFont(35)).foregroundStyle(movement(frame?.change))
                Text("vs previous close").foregroundStyle(Ink.muted)
                LevelOneHeader(book: model.book)
                Spacer()
                if let f = frame, let last = f.lastAt {
                    Text(Format.when(last) + "  ·  " + f.feed.uppercased()).foregroundStyle(Ink.muted)
                }
                Button("\(minutes) min") {
                    switch minutes {
                    case 30: minutes = 60
                    case 60: minutes = 120
                    default: minutes = 30
                    }
                }
                    .buttonStyle(RemoteStyle()).accessibilityLabel("Chart window, \(minutes) minutes")
            }.lineLimit(1).frame(height: 60).focusSection()
            if let f = frame {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(spacing: 20) {
                            Text("1m candles · Volume").font(.system(size: 29, weight: .bold))
                            Spacer()
                            legend("SMA 9", StudyColor.fast, [])
                            legend("SMA 20", StudyColor.slow, [8, 4])
                            legend("BB 20, 2", .white, [2, 4])
                            legend("VWAP", StudyColor.vwap, [12, 3, 2, 3])
                        }
                        CandlePlot(points: f.points, wicks: model.wicks, minutes: minutes, clock: f.asOf, minuteVolume: f.minuteVolume)
                        HStack {
                            Text("VWAP  " + tickerPrice(f.points.last.flatMap { $0.anchor == Int(f.anchor.timeIntervalSince1970) ? $0.av : nil }) + "   ·   " + Format.when(f.anchor))
                            Spacer()
                            Text("⊕ Bull wick").foregroundStyle(StudyColor.bullWick)
                            Text("◇− Bear wick").foregroundStyle(StudyColor.bearWick)
                            Spacer()
                            Text("↑ Hollow up   ↓ Filled down")
                        }.foregroundStyle(Ink.muted)
                    }.modifier(Surface(inset: 22)).frame(maxWidth: .infinity)
                    VStack(spacing: 12) {
                        LiveTapePanel(frame: f, address: address, receive: model.receive, sound: model.sound)
                        VStack(spacing: 10) {
                            volumeRow("Volume since 4 AM", count: f.volume, detail: Format.clockDate(f.volumeStart) + " ET")
                            Divider().overlay(Ink.border)
                            volumeRow("Current minute volume", count: f.minuteVolume, detail: Format.time(f.asOf) + " ET")
                        }.modifier(Surface(inset: 16))
                    }.frame(width: 478)
                }.frame(maxHeight: .infinity)
                if !model.status.isEmpty { Text(model.status).foregroundStyle(Ink.amber).lineLimit(1) }
            } else {
                Text(model.status).foregroundStyle(Ink.muted).padding(.top, 36)
                Spacer()
            }
            footer(frame)
        }.font(.system(size: 24, weight: .medium))
        .task(id: ChartRequest(address: address, ticker: ticker, active: phase == .active)) {
            await model.monitor(address, ticker: ticker, active: phase == .active)
        }
        .sheet(isPresented: $editing) {
            VStack(alignment: .leading, spacing: 24) {
                Text("Chart ticker").font(.system(size: 44, weight: .bold))
                TextField("Stock or ETF symbol", text: $draft).textInputAutocapitalization(.characters)
                    .autocorrectionDisabled().onSubmit(apply)
                if !inputError.isEmpty { Text(inputError).foregroundStyle(Ink.amber) }
                HStack { Button("Show chart", action: apply); Button("Cancel") { editing = false } }
            }.frame(width: 700)
        }
    }

    private func apply() {
        let value = draft.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard value.range(of: #"^[A-Z0-9][A-Z0-9.\-]{0,19}$"#, options: .regularExpression) != nil else {
            inputError = "Enter a ticker such as SPY, NVDA or BRK.B."; return
        }
        ticker = value; editing = false
    }

    private func legend(_ name: String, _ color: Color, _ dash: [CGFloat]) -> some View {
        HStack(spacing: 6) {
            Path { p in p.move(to: CGPoint(x: 0, y: 6)); p.addLine(to: CGPoint(x: 32, y: 6)) }
                .stroke(color, style: StrokeStyle(lineWidth: 3, dash: dash)).frame(width: 32, height: 12)
            Text(name)
        }
    }

    private func volumeRow(_ title: String, count: Int?, detail: String) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 23, weight: .semibold))
                Text(detail).font(valueFont(20)).foregroundStyle(Ink.muted)
            }
            Spacer(minLength: 0)
            Text(count.map(Format.count) ?? "—").font(valueFont(33))
                .lineLimit(1).minimumScaleFactor(0.82)
        }
    }

    private struct ChartRequest: Equatable { let address, ticker: String; let active: Bool }
}

struct ChartSessionRange: View {
    let frame: TickerFrame

    private var change: Double? {
        guard let prior = frame.previousClose, prior > 0, let point = frame.rangeLast else { return nil }
        return (point - prior) / prior * 100
    }

    var body: some View {
        let move = change ?? 0
        let tint = move > 0 ? StudyColor.up : move < 0 ? StudyColor.down : Ink.paper
        let arrow = move > 0 ? "↑" : move < 0 ? "↓" : "–"
        let endpoint = frame.regularClose == nil ? "Latest" : "Close"
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text("Session range").font(.system(size: 25, weight: .semibold))
                Text(frame.day).font(valueFont(20)).foregroundStyle(Ink.muted)
                Spacer(minLength: 4)
                Text("│ Prior close " + tickerPrice(frame.previousClose)).foregroundStyle(Ink.muted)
                Text(endpoint + " " + tickerPrice(frame.rangeLast))
                if let change {
                    Text(arrow + " " + Format.pct(change)).foregroundStyle(tint)
                }
            }.font(valueFont(23))
            HStack(spacing: 12) {
                Text("Low " + tickerPrice(frame.low))
                GeometryReader { proxy in
                    let inset: CGFloat = 9
                    let width = max(0, proxy.size.width - 2 * inset)
                    if let low = frame.low, let high = frame.high, high >= low {
                        let x = { (value: Double) -> CGFloat in
                            let fraction = high > low ? (value - low) / (high - low) : 0.5
                            return inset + width * min(1, max(0, fraction))
                        }
                        ZStack(alignment: .leading) {
                            Capsule().fill(Ink.muted.opacity(0.42)).frame(height: 5)
                            if let prior = frame.previousClose, let point = frame.rangeLast {
                                Capsule().fill(tint).frame(width: abs(x(point) - x(prior)), height: 9)
                                    .offset(x: min(x(prior), x(point)))
                            }
                            if let prior = frame.previousClose {
                                Rectangle().fill(Ink.paper).frame(width: 3, height: 26).offset(x: x(prior) - 1.5)
                            }
                            if let point = frame.rangeLast {
                                Circle().fill(tint).overlay { Circle().strokeBorder(Ink.background, lineWidth: 2) }
                                    .frame(width: 17, height: 17).offset(x: x(point) - 8.5)
                            }
                        }.frame(maxHeight: .infinity)
                    }
                }.frame(height: 28)
                Text("High " + tickerPrice(frame.high))
            }.font(valueFont(23))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .lineLimit(1)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("chartSessionRange")
    }
}

struct LevelOneHeader: View {
    @ObservedObject var book: ChartBook

    private func price(_ p: Double) -> String {
        let subcent = abs((p * 100).rounded() - p * 100) > 0.000001
        return Format.number(p, subcent ? 4 : 2)
    }

    private func side(_ priceValue: Double?, _ shares: Int?) -> String {
        guard let p = priceValue, p > 0 else { return "—" }
        return price(p) + " × " + (shares.map(Format.count) ?? "—")
    }

    private func metric(_ title: String, _ value: String, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 18, weight: .semibold)).foregroundStyle(Ink.muted)
            Text(value).font(valueFont(23)).minimumScaleFactor(0.68)
        }.lineLimit(1).frame(width: width, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { clock in
            let q = book.quote
            let held = q.map { clock.date.timeIntervalSince($0.t) > 30 } ?? false
            HStack(spacing: 16) {
                metric("Bid × shares", side(q?.bp, q?.bs), width: 212)
                metric("Ask × shares", side(q?.ap, q?.as), width: 212)
                metric(held ? "Spread · held" : "Spread", q?.spread.map { "$" + price($0) } ?? "—", width: 124)
            }
            .accessibilityHint(q.map { "Quote from " + Format.when($0.t) } ?? "Waiting for a quote")
        }
    }
}

private enum TapePosition: String {
    case below, bid, mid, ask, above, unknown
    var style: (label: String, spoken: String, color: Color) {
        switch self {
        case .below: return ("<B", "Below bid", Color(red: 242/255, green: 75/255, blue: 216/255))
        case .bid: return ("B", "At bid", Color(red: 1, green: 77/255, blue: 94/255))
        case .mid: return ("M", "Between bid and ask", Color(red: 242/255, green: 245/255, blue: 247/255))
        case .ask: return ("A", "At ask", Color(red: 34/255, green: 212/255, blue: 154/255))
        case .above: return (">A", "Above ask", Color(red: 1, green: 212/255, blue: 71/255))
        case .unknown: return ("—", "Quote unavailable", Ink.muted)
        }
    }
}

private struct LiveTapePanel: View {
    let frame: TickerFrame
    let address: String
    let receive: (LiveTapePacket) -> Void
    @Environment(\.scenePhase) private var phase
    @ObservedObject var sound: PrintSound
    @StateObject private var live = LiveTapeFeed()
    private static let clock: DateFormatter = {
        let f = DateFormatter(); f.locale = Format.locale
        f.timeZone = TimeZone(identifier: "America/New_York"); f.dateFormat = "HH:mm:ss.SSS"
        return f
    }()

    private var rows: [TickerFrame.Print] {
        guard let oldest = live.prints.last else { return Array(frame.prints.prefix(9)) }
        return Array((live.prints + frame.prints.filter { $0.t < oldest.t }).prefix(9))
    }

    var body: some View {
        let displayed = rows
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Time & Sales").font(.system(size: 31, weight: .bold))
                Spacer()
                Button(action: sound.toggle) {
                    Label(sound.isEnabled ? "On" : "Muted",
                          systemImage: sound.isEnabled ? "speaker.wave.2.fill" : "speaker.slash.fill")
                }
                .buttonStyle(RemoteStyle(selected: sound.isEnabled))
                .accessibilityLabel(sound.isEnabled ? "Mute tape" : "Enable tape sound")
            }
            HStack { Text("Time ET"); Spacer(); Text("Price").frame(width: 130, alignment: .trailing); Text("Shares").frame(width: 94, alignment: .trailing) }.foregroundStyle(Ink.muted)
            ForEach(Array(displayed.prefix(8).enumerated()), id: \.offset) { _, print in
                let position = (TapePosition(rawValue: print.quoteClass ?? "") ?? .unknown).style
                HStack(spacing: 5) {
                    Text(Self.clock.string(from: print.t))
                        .frame(width: 158, alignment: .leading)
                    Spacer(minLength: 0)
                    Text(position.label).accessibilityLabel(position.spoken)
                    Text(Format.number(print.p, print.p < 1 ? 4 : 2))
                    Text(Format.count(print.s)).frame(width: 94, alignment: .trailing)
                }.font(valueFont(24)).lineLimit(1).minimumScaleFactor(0.82)
                    .foregroundStyle(position.color)
            }
            if displayed.isEmpty { Text("Waiting for prints").foregroundStyle(Ink.muted) }
            Spacer(minLength: 0)
            Text(live.status == "Live ticks" ? "Live ticks · A ask / M inside / B bid" : live.status)
                .font(.system(size: 20)).foregroundStyle(live.status == "Live ticks" ? Ink.mint : Ink.muted)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).modifier(Surface(inset: 20))
        .task(id: TapeRequest(address: address, ticker: frame.symbol, active: phase == .active)) {
            await live.monitor(address: address, ticker: frame.symbol, active: phase == .active, sound: sound, receive: receive)
        }
    }

    private struct TapeRequest: Equatable { let address, ticker: String; let active: Bool }
}

private struct CandlePlot: View {
    let points: [TickerFrame.Candle]
    let wicks: [Int64: ImbalanceWick]
    let minutes: Int
    let clock: Date
    let minuteVolume: Int?

    private var latestWickDescription: String {
        let end = max(points.last?.t ?? clock, (minuteVolume ?? 0) > 0 ? clock : .distantPast)
        let first = Int64(end.timeIntervalSince1970) / 60 * 60 - Int64(minutes - 1) * 60
        for bar in points.reversed() {
            let minute = Int64(bar.t.timeIntervalSince1970)
            if minute < first { break }
            if let wick = wicks[minute] {
                let direction = wick.bullish ? "Bullish" : "Bearish"
                return ", " + direction + " imbalance wick at " + Format.time(bar.t) + ", open " + tickerPrice(wick.open)
                    + ", extreme " + tickerPrice(wick.extreme)
            }
        }
        return ""
    }

    var body: some View {
        Canvas { ctx, size in
            let currentMinute = Date(timeIntervalSince1970: floor(clock.timeIntervalSince1970 / 60) * 60)
            let volumeOnly = (minuteVolume ?? 0) > 0 && currentMinute > (points.last?.t ?? .distantPast)
            guard let end = volumeOnly ? currentMinute : points.last?.t else {
                ctx.draw(Text("No one-minute bars").foregroundColor(Ink.muted), at: CGPoint(x: size.width/2, y: size.height/2)); return
            }
            let count = min(120, max(2, minutes))
            let start = end.addingTimeInterval(-60 * Double(count - 1))
            let bars = points.filter { $0.t >= start }
            let width = max(1, size.width - 96), step = width / Double(count)
            let bottom = size.height - 28, top = 12.0
            let paneGap = 14.0
            let volumeHeight = max(0, (bottom * 0.27 - paneGap) / 2)
            let volumeTop = bottom - volumeHeight
            let priceBottom = volumeTop - paneGap
            var lo = Double.infinity, hi = -Double.infinity
            for b in bars {
                lo = min(lo, [b.l,b.lower,b.av,b.s9,b.s20].compactMap { $0 }.min() ?? b.l)
                hi = max(hi, [b.h,b.upper,b.av,b.s9,b.s20].compactMap { $0 }.max() ?? b.h)
                if let wick = wicks[Int64(b.t.timeIntervalSince1970)] {
                    lo = min(lo, wick.open, wick.extreme)
                    hi = max(hi, wick.open, wick.extreme)
                }
            }
            if bars.isEmpty { lo = points.last?.c ?? 0; hi = lo }
            let pad = max((hi-lo)*0.055, max(hi*0.000015, 0.0001))
            lo -= pad; hi += pad
            func x(_ t: Date) -> Double { step * (t.timeIntervalSince(start)/60 + 0.5) }
            func y(_ p: Double) -> Double { priceBottom - (p-lo)/(hi-lo)*(priceBottom-top) }
            func segment(_ a: CGPoint, _ b: CGPoint, _ color: Color, _ weight: CGFloat) {
                var path = Path(); path.move(to: a); path.addLine(to: b)
                ctx.stroke(path, with: .color(color), lineWidth: weight)
            }
            func caption(_ value: String, _ point: CGPoint, _ anchor: UnitPoint = .leading) {
                ctx.draw(Text(value).font(.system(size: 19).monospacedDigit()).foregroundColor(Ink.muted), at: point, anchor: anchor)
            }
            if bars.isEmpty {
                ctx.draw(Text("Waiting for a price-eligible trade").foregroundColor(Ink.muted),
                         at: CGPoint(x: width/2, y: (top+priceBottom)/2))
            }
            for i in 0...3 where !bars.isEmpty {
                let value = lo + Double(i)*(hi-lo)/3
                let yy = y(value)
                segment(CGPoint(x: 0,y: yy), CGPoint(x: width,y: yy), Ink.border, 1)
                caption(Format.number(value, hi < 1 ? 4 : 2), CGPoint(x: width+7,y: yy))
            }
            let peak = max(1, bars.map(\.v).max() ?? 0, volumeOnly ? minuteVolume ?? 0 : 0)
            caption(Double(peak).formatted(.number.notation(.compactName)), CGPoint(x: width+7,y: volumeTop+7))
            caption("0", CGPoint(x: width+7,y: bottom-8))
            for b in bars {
                let xx = x(b.t), up = b.c >= b.o, tint = up ? StudyColor.up : StudyColor.down
                segment(CGPoint(x: xx,y: y(b.h)), CGPoint(x: xx,y: y(b.l)), tint, 1.7)
                let body = CGRect(x: xx-step*0.34, y: min(y(b.o),y(b.c)), width: max(2,step*0.68), height: max(2,abs(y(b.o)-y(b.c))))
                ctx.fill(Path(body), with: .color(up ? Ink.panel : tint))
                ctx.stroke(Path(body), with: .color(tint), lineWidth: 1.7)
                let vh = max(1,(bottom-volumeTop)*Double(b.v)/Double(peak))
                ctx.fill(Path(CGRect(x: xx-step*0.34,y: bottom-vh,width: max(2,step*0.68),height: vh)), with: .color(tint.opacity(0.78)))
            }
            if volumeOnly, let volume = minuteVolume {
                let vh = max(1,(bottom-volumeTop)*Double(volume)/Double(peak))
                ctx.fill(Path(CGRect(x: x(currentMinute)-step*0.34, y: bottom-vh, width: max(2,step*0.68), height: vh)), with: .color(Ink.muted))
            }
            func line(_ field: KeyPath<TickerFrame.Candle,Double?>, _ color: Color, _ dash: [CGFloat], _ weight: CGFloat, anchored: Bool = false) {
                var path = Path(); var previous: TickerFrame.Candle?
                for b in bars {
                    guard let value = b[keyPath: field] else { previous = nil; continue }
                    let point = CGPoint(x: x(b.t),y: y(value))
                    if let p = previous, b.t.timeIntervalSince(p.t) <= 65, !anchored || b.anchor == p.anchor { path.addLine(to: point) }
                    else { path.move(to: point) }
                    previous = b
                }
                ctx.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: weight, lineCap: .round, dash: dash))
            }
            line(\.upper,.white.opacity(0.85),[2,4],1.8); line(\.lower,.white.opacity(0.85),[2,4],1.8)
            line(\.s9,StudyColor.fast,[],2.5); line(\.s20,StudyColor.slow,[8,4],2.5)
            line(\.av,StudyColor.vwap,[12,3,2,3],2.5,anchored: true)
            for b in bars {
                guard let wick = wicks[Int64(b.t.timeIntervalSince1970)] else { continue }
                let xx = x(b.t)
                let color = wick.bullish ? StudyColor.bullWick : StudyColor.bearWick
                var shaft = Path()
                shaft.move(to: CGPoint(x: xx, y: y(wick.open)))
                shaft.addLine(to: CGPoint(x: xx, y: y(wick.extreme)))
                ctx.stroke(shaft, with: .color(Ink.background), style: StrokeStyle(lineWidth: 9, lineCap: .round))
                ctx.stroke(shaft, with: .color(color), style: StrokeStyle(lineWidth: 5.5, lineCap: .round))

                let cy = wick.bullish ? y(min(b.l, wick.extreme)) + 15 : y(max(b.h, wick.extreme)) - 15
                let center = CGPoint(x: min(width - 9, max(9, xx)), y: min(priceBottom - 9, max(top + 9, cy)))
                let badge = CGRect(x: center.x - 8, y: center.y - 8, width: 16, height: 16)
                var shape = Path()
                if wick.bullish { shape.addEllipse(in: badge) }
                else {
                    shape.move(to: CGPoint(x: center.x, y: badge.minY))
                    shape.addLine(to: CGPoint(x: badge.maxX, y: center.y))
                    shape.addLine(to: CGPoint(x: center.x, y: badge.maxY))
                    shape.addLine(to: CGPoint(x: badge.minX, y: center.y))
                    shape.closeSubpath()
                }
                ctx.fill(shape, with: .color(color))
                ctx.stroke(shape, with: .color(Ink.background), lineWidth: 1.5)
                segment(CGPoint(x: center.x - 4, y: center.y), CGPoint(x: center.x + 4, y: center.y), Ink.background, 2)
                if wick.bullish {
                    segment(CGPoint(x: center.x, y: center.y - 4), CGPoint(x: center.x, y: center.y + 4), Ink.background, 2)
                }
            }
            for i in 0...3 {
                let time = start.addingTimeInterval(60 * Double((count-1)*i/3))
                caption(Format.time(time),CGPoint(x: x(time),y: bottom+16),i==0 ? .leading : i==3 ? .trailing : .center)
            }
        }.accessibilityIdentifier("tickerCandlePlot").accessibilityLabel("One-minute price and volume chart").accessibilityValue(points.last.map {
            "Close " + tickerPrice($0.c) + ", high " + tickerPrice($0.h) + ", low " + tickerPrice($0.l) + ", volume " + Format.count($0.v) + ", SMA nine " + Format.number($0.s9) + ", SMA twenty " + Format.number($0.s20) + ", VWAP " + Format.number($0.av) + ", upper band " + Format.number($0.upper) + ", lower band " + Format.number($0.lower) + latestWickDescription
        } ?? "No bars")
    }
}
