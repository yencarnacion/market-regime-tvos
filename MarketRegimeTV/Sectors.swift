import SwiftUI

struct SectorBoard: View {
    @ObservedObject var feed: MarketFeed

    static func ranked(_ sectors: [Quote]) -> [Quote] {
        sectors.sorted { a,b in
            let left = a.state == "current" ? a.changePct : nil
            let right = b.state == "current" ? b.changePct : nil
            if let left, let right, left != right { return left > right }
            if (left != nil) != (right != nil) { return left != nil }
            return a.symbol < b.symbol
        }
    }

    var body: some View {
        let rows = Self.ranked(feed.snapshot?.sectors ?? [])
        let extent = chartExtent(rows.compactMap { $0.state == "current" ? $0.changePct : nil }.map(abs).max() ?? 0)
        let spy = feed.snapshot?.sectorBenchmark
        VStack(alignment:.leading,spacing:13) {
            HStack(alignment:.firstTextBaseline) {
                Text("Sector performance").font(.system(size:46,weight:.semibold))
                Spacer()
                Text("SPY  " + Format.pct(spy?.changePct)).font(valueFont(32)).foregroundStyle(Ink.paper)
                if let state = Format.stale(spy?.state,spy?.asOf,held:feed.state.holdsOldValues) {
                    Text(state).font(.system(size:21)).foregroundStyle(Ink.amber)
                }
            }
            HStack {
                Text("S&P 500 sector ETFs  ·  Price change since prior close")
                Spacer()
                if let at = rows.compactMap(\.asOf).max() {
                    Text("Last trade  " + Format.clockTime(at) + " ET").font(valueFont(23))
                }
            }.font(.system(size:26)).foregroundStyle(Ink.muted)
            VStack(spacing:0) {
                HStack(spacing:18) {
                    label("Sector",21).frame(width:345,alignment:.leading)
                    label("ETF",21).frame(width:100,alignment:.leading)
                    HStack {Text(Format.pct(-extent,1)); Spacer(); Text("0%"); Spacer(); Text(Format.pct(extent,1))}
                        .font(valueFont(21)).foregroundStyle(Ink.muted)
                    label("Day",21).frame(width:148,alignment:.trailing)
                    label("vs SPY (pp)",21).frame(width:180,alignment:.trailing)
                }.frame(height:44)
                if rows.isEmpty {
                    Text("Sector quotes require the updated market server.").font(.system(size:30)).foregroundStyle(Ink.muted).padding(50)
                }
                ForEach(rows) { row in
                    Rectangle().fill(Ink.border).frame(height:1)
                    HStack(spacing:18) {
                        Text(row.name ?? row.symbol).font(.system(size:29,weight:.medium)).frame(width:345,alignment:.leading)
                        Text(row.symbol).font(.system(size:27,weight:.semibold)).foregroundStyle(Ink.muted).frame(width:100,alignment:.leading)
                        let stale = Format.stale(row.state,row.asOf,held:feed.state.holdsOldValues)
                        if let stale {
                            Text(stale).font(.system(size:23)).foregroundStyle(Ink.amber).frame(maxWidth:.infinity)
                        } else if let pct = row.changePct {
                            GeometryReader { geo in
                                let mid = geo.size.width/2, width = min(1, abs(pct)/extent)*mid
                                ZStack(alignment:.leading) {
                                    Rectangle().fill(Ink.border).frame(width:2,height:42).offset(x:mid-1)
                                    Rectangle().fill(movement(pct)).frame(width:width,height:12).offset(x:pct < 0 ? mid-width : mid)
                                }.frame(height:42)
                            }.frame(height:42)
                        } else { Text("Prior close unavailable").font(.system(size:23)).foregroundStyle(Ink.muted).frame(maxWidth:.infinity) }
                        Text(Format.pct(row.changePct)).font(valueFont(30)).foregroundStyle(stale == nil ? movement(row.changePct) : Ink.muted)
                            .frame(width:148,alignment:.trailing)
                        let excess = stale == nil ? row.vsSPY : nil
                        Text(excess.map { ($0 > 0 ? "+" : "") + Format.number($0) } ?? "—")
                            .font(valueFont(28)).foregroundStyle(Ink.paper).frame(width:180,alignment:.trailing)
                    }.frame(height:46)
                }
            }.modifier(Surface())
            Text("vs SPY = sector day change minus SPY day change, in percentage points.")
                .font(.system(size:23)).foregroundStyle(Ink.muted)
        }
    }
}
