import SwiftUI

struct MarketsScreen: View {
    @ObservedObject var feed: MarketFeed
    @State private var showIndices = true
    @State private var page = 0
    private let pageSize = 6

    var body: some View {
        let list = (showIndices ? feed.snapshot?.indices : feed.snapshot?.equities) ?? []
        let nasdaq = feed.snapshot?.nasdaqETF ?? feed.snapshot?.equities.first { $0.symbol == "ONEQ" }
        let pages = max(1, (list.count + pageSize - 1) / pageSize)
        let current = min(page, pages - 1)
        return VStack(alignment: .leading, spacing: 22) {
            HStack {
                Text("Markets").font(.system(size: 48, weight: .semibold))
                Spacer()
                Button("Indices") { showIndices = true; page = 0 }.buttonStyle(RemoteStyle(selected: showIndices))
                Button("Equities") { showIndices = false; page = 0 }.buttonStyle(RemoteStyle(selected: !showIndices))
            }
            HStack(spacing: 20) {
                Text("Nasdaq Composite ETF").font(.system(size: 34, weight: .semibold))
                Text("ONEQ").font(valueFont(25)).foregroundStyle(Ink.muted)
                Text(Format.number(nasdaq?.value)).font(valueFont(40))
                Text(Format.pct(nasdaq?.changePct)).font(valueFont(29)).foregroundStyle(movement(nasdaq?.changePct))
                Spacer()
                Text(nasdaq.flatMap { feed.snapshot?.overnightQuote($0, held: feed.state.holdsOldValues) }
                     ?? Format.stale(nasdaq?.state, nasdaq?.asOf, held: feed.state.holdsOldValues)
                     ?? nasdaq?.asOf.map { Format.clockTime($0) + " ET" } ?? "Waiting for quote")
                    .font(valueFont(24)).foregroundStyle(Ink.muted).lineLimit(1).minimumScaleFactor(0.8)
            }.modifier(Surface(inset: 16))
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 18) {
                    label("Instrument").frame(maxWidth: .infinity, alignment: .leading)
                    label(showIndices ? "Level" : "Last price").frame(width: 195, alignment: .trailing)
                    if !showIndices { label("Day change").frame(width: 195, alignment: .trailing) }
                    label(showIndices ? "Observed (ET)" : "Last price (ET)").frame(width: 335, alignment: .trailing)
                    label(showIndices ? "State" : "Last price state").frame(width: 195, alignment: .trailing)
                }.padding(.bottom, 16)
                ForEach(Array(list.dropFirst(current * pageSize).prefix(pageSize))) { q in
                    Rectangle().fill(Ink.border).frame(height: 1)
                    HStack(spacing: 18) {
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(q.symbol).font(.system(size: 32, weight: .bold)).frame(minWidth: 100, alignment: .leading)
                                if marketName(q.symbol) != q.symbol {
                                    Text(marketName(q.symbol)).font(.system(size: 26)).foregroundStyle(Ink.muted).lineLimit(1)
                                }
                            }
                            if let book = feed.snapshot?.overnightQuote(q, held: feed.state.holdsOldValues) {
                                Text(book).font(valueFont(21)).foregroundStyle(Ink.muted).lineLimit(1).minimumScaleFactor(0.8)
                            }
                        }
                        Spacer(minLength: 4)
                        Text(Format.number(q.value)).font(valueFont(34)).frame(width: 195, alignment: .trailing)
                        if !showIndices {
                            Text(Format.pct(q.changePct)).font(valueFont(30)).foregroundStyle(movement(q.changePct))
                                .frame(width: 195, alignment: .trailing)
                        }
                        Text(q.asOf.map(Format.when) ?? "—").font(valueFont(25)).frame(width: 335, alignment: .trailing)
                        let state = q.value == nil ? "Unavailable" : (feed.state.holdsOldValues ? "Stale" : q.state.capitalized)
                        Text(state).font(.system(size: 26, weight: .medium))
                            .foregroundStyle(state == "Current" ? Ink.mint : Ink.amber).frame(width: 195, alignment: .trailing)
                    }.frame(height: 69)
                }
                if list.isEmpty {
                    Text("Waiting for the server’s market list").foregroundStyle(Ink.muted).padding(.vertical, 40)
                }
                Spacer(minLength: 0)
            }.frame(height: 500).modifier(Surface())
            HStack {
                Text("\(Format.count(list.count)) instruments").foregroundStyle(Ink.muted)
                Spacer()
                if pages > 1 {
                    Button("Previous") { page = max(0, current-1) }.buttonStyle(RemoteStyle()).disabled(current == 0)
                    Text("\(current+1) / \(pages)").font(valueFont(26)).padding(.horizontal, 10)
                    Button("Next") { page = min(pages-1, current+1) }.buttonStyle(RemoteStyle()).disabled(current == pages-1)
                }
            }.font(.system(size: 26))
        }
    }
}

struct ServerScreen: View {
    @State private var showVoice = false
    @AppStorage(OverviewRotation.key) private var interval = OverviewRotation.defaultSeconds
    @ObservedObject var feed: MarketFeed
    var showOverview: () -> Void
    @State private var draft = ""
    @State private var validation: String?
    @State private var rotationDraft = ""

    private func setRotation(_ seconds: Int) {
        interval = seconds
        rotationDraft = OverviewRotation.choices.contains(seconds) ? "" : String(seconds)
    }

    private func applyCustomRotation() {
        if let seconds = OverviewRotation.seconds(from: rotationDraft) { setRotation(seconds) }
    }

    private static let sourceNames = [
        "alpaca": "Alpaca equities", "alpaca_stream": "Alpaca live trades", "breadth": "Stock breadth", "databento": "Databento indices",
        "charts": "Benchmark charts", "sectors": "Sector ETFs"
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 25) {
            Text("Server connection").font(.system(size: 49, weight: .semibold))
            HStack(alignment: .top, spacing: 26) {
                VStack(alignment: .leading, spacing: 24) {
                    label("Ubuntu server")
                    Text("Enter the LAN address printed by ./go.sh.")
                        .font(.system(size: 29)).foregroundStyle(Ink.paper)
                    TextField("192.168.1.20:8080", text: $draft)
                        .font(.system(size: 30)).keyboardType(.URL).textInputAutocapitalization(.never)
                        .autocorrectionDisabled().accessibilityLabel("Server address")
                    if let validation { Text(validation).font(.system(size: 24)).foregroundStyle(Ink.amber) }
                    HStack(spacing: 16) {
                        Button("Connect") {
                            do { try feed.connect(draft); showOverview() }
                            catch { validation = error.localizedDescription }
                        }.buttonStyle(RemoteStyle(selected: true))
                        if feed.state != .demo {
                            Button("View demo") { feed.demo(); showOverview() }.buttonStyle(RemoteStyle())
                        }
                    }
                    Spacer()
                    Text("Default port 8080  ·  /api/v1/market")
                        .font(.system(size: 22, design: .monospaced)).foregroundStyle(Ink.muted)
                }.frame(maxWidth: .infinity, alignment: .leading).modifier(Surface())
                VStack(alignment: .leading, spacing: 16) {
                    label("Connection status")
                    Text(feed.state.label).font(.system(size: 42, weight: .semibold))
                    if case .retrying(let detail) = feed.state {
                        Text(detail).font(.system(size: 25)).foregroundStyle(Ink.amber)
                    } else if feed.state == .demo {
                        Text("Showing a sample market session.").font(.system(size: 26)).foregroundStyle(Ink.muted)
                    }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 9) {
                            ForEach(["alpaca", "alpaca_stream", "breadth", "databento", "charts", "sectors", "calendar", "regime"], id: \.self) { key in
                                Rectangle().fill(Ink.border).frame(height: 1)
                                let source = feed.snapshot?.sources[key]
                                HStack {
                                    Text(Self.sourceNames[key] ?? key)
                                    Spacer()
                                    Text(feed.state == .demo ? "Demo" : feed.state.holdsOldValues ? "Unknown" : source?.status.capitalized ?? "Waiting")
                                        .foregroundStyle(source?.status == "ok" && !feed.state.holdsOldValues ? Ink.mint : Ink.amber)
                                }.font(.system(size: 28))
                                if feed.state == .receiving, let detail = source?.detail {
                                    Text(detail).font(.system(size: 23)).foregroundStyle(Ink.muted)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }.frame(maxWidth: .infinity, alignment: .leading).modifier(Surface())
            }.frame(height: 545)
            HStack(spacing:20) {
                Button("Voice alerts") { showVoice = true }.buttonStyle(RemoteStyle())
                Text("Overview rotation").font(.system(size:26)).foregroundStyle(Ink.muted)
                ForEach(OverviewRotation.choices, id:\.self) { seconds in
                    Button("\(seconds)s") { setRotation(seconds) }.buttonStyle(RemoteStyle(selected:interval == seconds))
                }
                TextField("Custom seconds", text: $rotationDraft)
                    .keyboardType(.numberPad).font(valueFont(27)).frame(width: 260)
                    .accessibilityLabel("Custom rotation in seconds")
                    .onSubmit { applyCustomRotation() }
                Button("Set", action: applyCustomRotation)
                    .buttonStyle(RemoteStyle(selected: !OverviewRotation.choices.contains(interval) && rotationDraft == String(interval)))
                    .disabled(OverviewRotation.seconds(from: rotationDraft) == nil)
                if !rotationDraft.isEmpty && OverviewRotation.seconds(from: rotationDraft) == nil {
                    Text("Use a positive whole number.").font(.system(size: 22)).foregroundStyle(Ink.amber)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).focusSection()
        }.onAppear {
            draft = feed.suggestedAddress
            rotationDraft = OverviewRotation.choices.contains(interval) ? "" : String(interval)
        }.sheet(isPresented:$showVoice) { VoiceSettings() }
    }
}
