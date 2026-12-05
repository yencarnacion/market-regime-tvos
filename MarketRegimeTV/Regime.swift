import SwiftUI

struct TradingSession: Decodable {
    var phase, venue, feed: String
    var trade_date: String?
    var start, end, next_open, last_close: Date?
    var feedLabel: String {
        switch feed {
        case "boats": return "Blue Ocean"
        case "overnight": return "Indicative"
        default: return feed.uppercased()
        }
    }
    var displayPhase: String {
        ["unknown":"Calendar unavailable","closed":"Market closed","regular":"Regular session","premarket":"Premarket",
         "afterhours":"After hours","overnight":"Overnight"][phase] ?? phase
    }
}
struct PhasePrices: Decodable { let start, through: Date; let closes: [Double?] }
struct PressurePoint: Decodable { let at:Date; let net, compared:Int }
struct TapeReading: Decodable { let vwap, price, phase_low: Double; let minutes:Int }
struct SetupCount: Decodable { let hits,trials:Int }
struct SampleOutcomes: Decodable { let breakouts,reversions:SetupCount }
struct RegimeReading: Decodable {
    var outcomes: SampleOutcomes? = nil
    let bias, breakouts, reversion, quality, phase: String
    let as_of: Date?
    let reasons:[String]
    let tape:TapeReading?
}
struct SessionReview: Decodable { let date:String; let close:Date; let spy_pct, qqq_pct:Double?; var prices:[String:Double]? = nil; let regime:RegimeReading?; let breadth:Breadth? }
struct SpokenEvent: Decodable {
    let id: String
    let at: Date
    let text: String
    var language: String? = nil

    var englishText: String? {
        if language == "en" { return text }
        // Earlier servers publish the confirmed ratings only in this Spanish sentence.
        // Read the event itself because the live ratings may have changed since confirmation.
        guard language == nil,
              let match = text.wholeMatch(of: #/Sesgo (alcista|bajista|neutral)\. Condiciones (favorables|desfavorables|mixtas) para rupturas y (favorables|desfavorables|mixtas) para la reversión al precio medio ponderado por volumen\.( Cobertura limitada\.)?/#)
        else { return nil }
        let biases: [Substring: String] = ["alcista": "bullish", "bajista": "bearish", "neutral": "neutral"]
        let ratings: [Substring: String] = ["favorables": "favorable", "desfavorables": "unfavorable", "mixtas": "mixed"]
        guard let bias = biases[match.1], let breakouts = ratings[match.2],
              let reversion = ratings[match.3] else { return nil }
        let message = "Equity bias is \(bias). Conditions for directional breakouts are \(breakouts). Conditions for reversion to volume-weighted average price are \(reversion)."
        return match.4 == nil ? message : message + " Market data coverage is limited."
    }
}

struct RegimeBoard: View {
    @ObservedObject var feed:MarketFeed
    var alongsideVideo = false
    private var data:MarketSnapshot? { feed.snapshot }
    var body: some View {
        let s = data?.session
        let r = data?.regime
        let closed = s?.phase=="closed"
        let reading = closed ? data?.lastSession?.regime : r
        let available = (closed || !feed.state.holdsOldValues) && ["limited","supported"].contains(reading?.quality ?? "")
        VStack(alignment:.leading,spacing:16) {
            HStack(alignment:.firstTextBaseline) {
                Text(s?.displayPhase ?? "Market regime").font(.system(size:48,weight:.bold))
                if let s {
                    Text(s.feedLabel + (s.venue == "exchange pause" ? " · exchanges open at 9 PM ET" : ""))
                        .font(valueFont(24)).foregroundStyle(Ink.muted)
                }
                Spacer()
                if let next=s?.next_open { Text("Next regular open   " + Format.when(next)).font(valueFont(26)) }
            }
            if let s, let end=s.end {
                Text((s.phase == "closed" ? "Scheduled coverage resumes " : "Phase ends ") + Format.when(end) +
                     (s.trade_date.map { "   ·   Trade date " + $0 } ?? "")).font(valueFont(24)).foregroundStyle(Ink.muted)
            }
            HStack(spacing:18) {
                if closed && reading==nil {
                    metric("Last close · SPY",Format.pct(data?.lastSession?.spy_pct),tint:Ink.paper)
                    metric("Last close · QQQ",Format.pct(data?.lastSession?.qqq_pct),tint:Ink.paper)
                    metric("Live setups","Paused",tint:Ink.muted)
                } else {
                    metric(closed ? "Last regular bias" : "Equity bias",available ? reading?.bias : nil, tint: reading?.bias == "bearish" ? Ink.coral : reading?.bias == "bullish" ? Ink.mint : Ink.paper)
                    metric(closed ? "Last regular breakouts" : "Directional breakouts",available ? reading?.breakouts : nil,tint:setupColor(reading?.breakouts))
                    metric(closed ? "Last regular reversion" : "Reversion to VWAP",available ? reading?.reversion : nil,tint:setupColor(reading?.reversion))
                }
            }
            HStack(alignment:.top,spacing:20) {
                VStack(alignment:.leading,spacing:10) {
                    if s?.phase == "closed" {
                        Text("Last regular session").font(.system(size:34,weight:.semibold))
                        if let c=data?.lastSession {
                            Text(Format.when(c.close)).font(valueFont(24)).foregroundStyle(Ink.muted)
                            Text("SPY  " + Format.pct(c.spy_pct) + "     QQQ  " + Format.pct(c.qqq_pct)).font(valueFont(36))
                            if let last=c.regime, let at=last.as_of {
                                Text("Last reading  ·  " + last.bias.capitalized + "  ·  " + Format.when(at)).font(valueFont(25))
                            }
                            if let b=c.breadth {Text("Advancing " + Format.count(b.advancing) + "   ·   Declining " + Format.count(b.declining)).font(valueFont(25))}
                        } else { Text("Waiting for the last regular close").foregroundStyle(Ink.muted) }
                    } else {
                        Text("SPY · current phase").font(.system(size:34,weight:.semibold))
                        if let c=data?.phaseChart, c.closes.contains(where:{$0 != nil}) {
                            TapeLine(samples:c.closes).frame(height:(data?.pressure?.isEmpty == false ? 56 : 90))
                            HStack { Text(Format.time(c.start));Spacer();Text(Format.time(c.through)+" ET") }.font(valueFont(21)).foregroundStyle(Ink.muted)
                        }
                        if let t = r?.tape {
                            let spy = data?.sectorBenchmark
                            let live = spy?.state == "current" && !feed.state.holdsOldValues &&
                                spy?.asOf.map { $0 >= (s?.start ?? .distantFuture) } == true ? spy?.value : nil
                            Text((live == nil ? "Bar close " : "Last ") + Format.number(live ?? t.price) +
                                 "    VWAP " + Format.number(t.vwap) + "    Low " + Format.number(t.phase_low > 0 ? t.phase_low : nil))
                                .font(valueFont(25))
                        }
                        if let p=data?.pressure?.last, s?.phase=="regular" {
                            Text("Snapshot pressure · up − down  " + (p.net > 0 ? "+" : "") + String(p.net) + " / " + String(p.compared) + " updates").font(valueFont(23))
                            if let points=data?.pressure, points.count>1 { TapeLine(samples:points.map{Double($0.net)},signed:true).frame(height:36) }
                        }
                    }
                    Spacer(minLength:0)
                }.frame(maxWidth:.infinity,alignment:.leading).modifier(Surface(inset:22))
                VStack(alignment:.leading,spacing:10) {
                    Text(closed ? "Last session evidence" : "Evidence").font(.system(size:34,weight:.semibold))
                    Text(feed.state.holdsOldValues ? "Disconnected · readings held" : (reading?.quality.capitalized ?? "Unavailable") + (reading?.as_of.map{" · "+Format.when($0)} ?? ""))
                        .font(valueFont(23)).foregroundStyle(Ink.amber)
                    ForEach(reading?.reasons ?? [closed ? "Live assessments resume with fresh observations in the next session." : "Waiting for the updated server."],id:\.self) { Text($0).font(.system(size:25)).fixedSize(horizontal:false,vertical:true) }
                    Spacer(minLength:0)
                }.frame(maxWidth:.infinity,alignment:.leading).modifier(Surface(inset:22))
            }.frame(height:300)
            HStack(spacing:16) {
                ForEach(["UUP","GLD","USO","TNX","VIX"],id:\.self) { symbol in
                    let q = symbol=="VIX" ? data?.vix : data?.macro?.first{$0.symbol==symbol}
                    VStack(alignment:.leading,spacing:4) {
                        HStack {
                            Text(["UUP":"Dollar · UUP","GLD":"Gold · GLD","USO":"Oil · USO","TNX":"10Y yield · TNX","VIX":"Spot VIX"][symbol]!).font(.system(size: alongsideVideo ? 23 : 25,weight:.medium)).lineLimit(1).minimumScaleFactor(0.8)
                            if symbol == "VIX", let open = feed.vixChart?.current.open {
                                Spacer()
                                Text("Open " + Format.number(open)).font(valueFont(20)).fixedSize().foregroundStyle(Ink.muted)
                            }
                        }
                        HStack(spacing: 10) {
                            Text(symbol=="TNX" ? (q?.value.map{Format.number($0/10,3)+"%"} ?? "—") : symbol=="VIX" ? Format.number(q?.value) : Format.pct(q?.changePct)).font(valueFont(35)).fixedSize()
                            if symbol == "VIX" {
                                SessionLine(history: data?.volatilityHistory(feed.vixChart), compact: true).frame(height: 42)
                            }
                        }
                        Text(q?.asOf.map { (q?.state=="current" && !feed.state.holdsOldValues ? "" : "Last · ") + Format.when($0) } ?? "Unavailable").font(valueFont(18)).lineLimit(1).minimumScaleFactor(0.78).foregroundStyle(q?.state=="current" && !feed.state.holdsOldValues ? Ink.muted : Ink.amber)
                    }.frame(maxWidth:.infinity,alignment:.leading).modifier(Surface(inset:16))
                        .frame(width: alongsideVideo && symbol == "VIX" ? 292 : nil)
                }
            }
            Text(r?.outcomes.map { "SPY targets reached within 15 min this phase   ·   Breakouts " + String($0.breakouts.hits) + "/" + String($0.breakouts.trials) + "   ·   Low-to-VWAP " + String($0.reversions.hits) + "/" + String($0.reversions.trials) + "   ·   Descriptive sample" } ?? "Setup conditions are qualitative estimates for SPY and QQQ. ETF moves use the preceding regular close.").font(.system(size:22)).foregroundStyle(Ink.muted)
        }
    }
    private func setupColor(_ value:String?)->Color { value=="favorable" ? Ink.mint : value=="unfavorable" ? Ink.coral : Ink.paper }
    private func metric(_ title:String,_ value:String?,tint:Color)->some View {
        VStack(alignment:.leading,spacing:5) {
            label(title,22)
            Text(value?.capitalized ?? "Unrated").font(.system(size:49,weight:.semibold)).foregroundStyle(value == nil ? Ink.muted : tint)
        }.frame(maxWidth:.infinity,alignment:.leading).modifier(Surface(inset:20))
    }
}
private struct TapeLine:View {
    let samples:[Double?]
    var signed=false
    var body:some View {
        Canvas { ctx,size in
            let values=samples.compactMap{$0}
            guard var lo=values.min(),var hi=values.max() else{return}
            if signed {hi=max(abs(lo),abs(hi));lo = -hi}
            func y(_ value:Double)->CGFloat {hi==lo ? size.height/2 : 2+(size.height-4)*(hi-value)/(hi-lo)}
            if signed {
                var zero=Path();zero.move(to:.init(x:0,y:y(0)));zero.addLine(to:.init(x:size.width,y:y(0)))
                ctx.stroke(zero,with:.color(Ink.muted),style:StrokeStyle(lineWidth:1,dash:[5,5]))
            }
            var line=Path(),connected=false
            for (i,v) in samples.enumerated(){
                guard let v else{connected=false;continue}
                let pt=CGPoint(x:size.width*Double(i)/Double(max(1,samples.count-1)),y:y(v))
                if connected{line.addLine(to:pt)}else{line.move(to:pt);ctx.fill(Path(ellipseIn:CGRect(x:pt.x-1.5,y:pt.y-1.5,width:3,height:3)),with:.color(Ink.paper))}
                connected=true
            }
            ctx.stroke(line,with:.color(Ink.paper),lineWidth:3)
        }.accessibilityHidden(true)
    }
}
