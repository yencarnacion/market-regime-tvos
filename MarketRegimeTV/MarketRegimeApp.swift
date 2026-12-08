import SwiftUI
import UIKit

enum OverviewRotation {
    static let key = "sectorRotationSeconds"
    static let defaultSeconds = 15
    static let choices = [defaultSeconds, 30, 45, 60, 90]

    static func seconds(from entry: String) -> Int? {
        let digits = entry.trimmingCharacters(in: .whitespacesAndNewlines)
        guard digits.allSatisfy({ $0 >= "0" && $0 <= "9" }),
              let seconds = UInt32(digits), seconds > 0 else { return nil }
        return Int(seconds)
    }

    static func migrate(_ defaults: UserDefaults) {
        let flag = "migratedOverviewRotationTo15"
        guard !defaults.bool(forKey: flag) else { return }
        if defaults.integer(forKey: key) == 45 {
            defaults.set(defaultSeconds, forKey: key)
        }
        defaults.set(true, forKey: flag)
    }
}

@main
struct MarketRegimeApp: App {
    init() {
        let defaults = UserDefaults.standard
        OverviewRotation.migrate(defaults)
        guard !defaults.bool(forKey: "migratedEnglishVoiceSettings") else { return }
        if defaults.string(forKey: "kokoroSpeechURL") == "http://10.17.17.99:8880/v1/audio/speech" {
            defaults.removeObject(forKey: "kokoroSpeechURL")
        }
        if let voice = defaults.string(forKey: "kokoroVoice"), !RegimeSpeech.isEnglishVoice(voice) {
            defaults.removeObject(forKey: "kokoroVoice")
        }
        defaults.set(true, forKey: "migratedEnglishVoiceSettings")
    }
    var body: some Scene { WindowGroup { Dashboard() } }
}

private enum Screen: String, CaseIterable { case overview = "Overview", sectors = "Sectors", markets = "Markets", server = "Server", regime = "Regime", chart = "Chart" }
private struct Session: Equatable { let active: Bool; let revision: Int }

struct Dashboard: View {
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage(OverviewRotation.key) private var interval = OverviewRotation.defaultSeconds
    @AppStorage("holdDashboard") private var hold = false
    @State private var openedLive = false
    @StateObject private var speech = RegimeSpeech()
    @StateObject private var video = LiveVideo()
    @AppStorage("liveVideoMuted") private var videoMuted = true
    @AppStorage("speakRegime") private var speak = true
    private enum Slide: String {
        case benchmarks = "Benchmarks", sectors = "Sectors", regime = "Regime"
    }
    @State private var slide = Slide.benchmarks
    @State private var detailSymbol: String?
    @State private var viewGeneration = 0
    @StateObject private var feed = MarketFeed()
    @State private var screen = Screen.overview
    @FocusState private var navFocus: Screen?

    var body: some View {
        GeometryReader { proxy in
            let scale = min(proxy.size.width / 1920, proxy.size.height / 1080)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 15) {
                    BrandMark()
                    Text("Market Regime").font(.system(size: 46, weight: .bold)).tracking(-1.5)
                    HStack(spacing: 10) {
                        Circle().fill(statusColor).frame(width: 12, height: 12)
                        Text(headerStatus).font(.system(size: 25, weight: .medium)).foregroundStyle(Ink.muted)
                    }.padding(.leading, 16)
                    Spacer()
                    ForEach(Screen.allCases, id: \.self) { tab in
                        Button(tab.rawValue) { select(tab) }
                            .buttonStyle(RemoteStyle(selected: screen == tab))
                            .focused($navFocus, equals: tab)
                            .accessibilityAddTraits(screen == tab ? .isSelected : [])
                    }
                }.frame(height: 73).focusSection()
                Rectangle().fill(Ink.border).frame(height: 1.5).padding(.top, 18).padding(.bottom, 34)
                HStack(alignment: .top, spacing: 22) {
                    page.frame(maxWidth: .infinity, alignment: .topLeading)
                    if showsVideo {
                        VStack(spacing: 16) {
                            LiveVideoPanel(video: video, muted: $videoMuted)
                            SpotVolatilityCard(feed: feed).frame(height: 368)
                        }.frame(width: 520)
                    }
                }
                if screen != .chart {
                    Spacer(minLength: 12)
                    footerRow(chart: nil)
                }
            }
            .padding(.horizontal, 84).padding(.vertical, 55)
            .frame(width: 1920, height: 1080).foregroundStyle(Ink.paper)
            .overlay { MarketAlertCue(alert: speech.playingAlert) }
            .scaleEffect(scale).position(x: proxy.size.width/2, y: proxy.size.height/2)
        }.background(Ink.background).ignoresSafeArea().preferredColorScheme(.dark)
            .environment(\.timeZone, TimeZone(identifier:"America/New_York")!)
            .environmentObject(speech)
            .onChange(of: availableSlides) { _, available in
                if !available.contains(slide) {
                    slide = .benchmarks
                    viewGeneration += 1
                }
            }
            .onChange(of: feed.state) { _, state in
                if state == .receiving && !openedLive && feed.snapshot?.session != nil {
                    openedLive = true
                    guard screen == .overview else { return }
                    select(.overview)
                    slide = .regime
                    navFocus = .overview
                } else if state == .demo { openedLive = false }
            }
            .task(id: VoiceUpdate(live: phase == .active && feed.state == .receiving && speak, event: feed.snapshot?.announcement?.id, vixTime: feed.snapshot?.vix?.asOf, vixState: feed.snapshot?.vix?.state, address:feed.address)) {
                await speech.observe(feed.snapshot?.announcement, vix:feed.snapshot?.vix, active:phase == .active && feed.state == .receiving && speak, address:feed.address)
            }
            .onChange(of: videoMuted, initial: true) { _, muted in video.setMuted(muted) }
            .task(id: phase == .active && (showsVideo || !videoMuted)) {
                if phase == .active && (showsVideo || !videoMuted) { await video.monitor() }
            }
            .defaultFocus($navFocus, .overview)
            .task(id: Session(active: phase == .active, revision: feed.revision)) {
                UIApplication.shared.isIdleTimerDisabled = phase == .active
                await feed.monitor(active: phase == .active)
            }
            .task(id: Rotation(enabled: canRotate, interval: interval, generation: viewGeneration, feedRevision:feed.revision)) {
                guard canRotate else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for:.seconds(interval)) } catch { return }
                    guard !Task.isCancelled && canRotate else { return }
                    cycle(forward: true)
                }
            }
            .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
            .onExitCommand(perform: screen == .overview && detailSymbol == nil && slide == .benchmarks ? nil : { select(.overview); navFocus = .overview })
    }

    private func footerRow(chart: TickerFrame?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle().fill(Ink.border).frame(height: 1.5).padding(.bottom, 10)
            HStack(spacing: 15) {
                if showsVideo && canCycle {
                    HStack(spacing: 12) {
                        cardArrow(forward: false)
                        Text(slide.rawValue).font(.system(size: 28, weight: .semibold))
                            .frame(width: 180)
                        cardArrow(forward: true)
                    }.focusSection()
                }
                if let chart {
                    ChartSessionRange(frame: chart)
                } else if !showsVideo || !canCycle || feed.state != .receiving || !feedIssues.isEmpty {
                    Image(systemName: "waveform.path.ecg").foregroundStyle(Ink.mint)
                    Text(footer).font(.system(size: 24, weight: .medium)).foregroundStyle(Ink.muted)
                        .lineLimit(1)
                }
                if chart == nil { Spacer() }
                if !showsVideo {
                    Button { videoMuted.toggle() } label: { VideoMuteLabel(muted: videoMuted) }
                        .buttonStyle(RemoteStyle()).accessibilityIdentifier("videoMute")
                }
                if screen == .overview && detailSymbol == nil && canCycle {
                    Button(hold ? "Resume rotation" : "Hold view · \(interval)s") { hold.toggle() }
                        .buttonStyle(RemoteStyle(selected:hold))
                }
                NewYorkClock().padding(.leading, 16)
            }
        }
    }

    private var showsVideo: Bool {
        screen == .overview && detailSymbol == nil
    }

    @ViewBuilder private var page: some View {
        switch screen {
        case .overview:
            if let detailSymbol, let snapshot = feed.snapshot, let q = snapshot.equities.first(where: { $0.symbol == detailSymbol }) {
                BenchmarkDetail(quote:q, snapshot:snapshot, held:feed.state.holdsOldValues) {
                    select(.overview)
                    navFocus = .overview
                }
            } else if slide == .regime && feed.snapshot?.session != nil {
                RegimeBoard(feed: feed, alongsideVideo: true)
            } else if slide == .sectors && hasSectors {
                SectorBoard(feed: feed)
            } else {
                Overview(feed: feed) { detailSymbol = $0 }
            }
        case .sectors: SectorBoard(feed: feed)
        case .regime: RegimeBoard(feed: feed)
        case .chart: TickerChartScreen(address: feed.address, footer: footerRow(chart:))
        case .markets: MarketsScreen(feed: feed)
        case .server: ServerScreen(feed: feed) { select(.overview); navFocus = .overview }
        }
    }

    private struct VoiceUpdate: Equatable { let live:Bool; let event:String?; let vixTime:Date?; let vixState:String?; let address:String }
    private var headerStatus: String {
        if feed.state == .receiving, let s = feed.snapshot?.session { return s.displayPhase + " · NY" }
        return feed.state.label
    }
    private struct Rotation: Equatable { let enabled:Bool; let interval, generation, feedRevision:Int }
    private var hasSectors: Bool { feed.snapshot?.session?.phase != "closed" && feed.snapshot?.sectors?.contains { $0.changePct != nil && $0.state == "current" } == true }
    private var availableSlides: [Slide] {
        var slides: [Slide] = [.benchmarks]
        if hasSectors { slides.append(.sectors) }
        if feed.snapshot?.session != nil { slides.append(.regime) }
        return slides
    }
    private var canCycle: Bool { availableSlides.count > 1 }

    private func cycle(forward: Bool) {
        let slides = availableSlides
        let current = slides.firstIndex(of: slide) ?? 0
        let step = forward ? 1 : -1
        slide = slides[(current + step + slides.count) % slides.count]
    }

    private func cardArrow(forward: Bool) -> some View {
        Button {
            cycle(forward: forward)
            viewGeneration += 1
        } label: {
            Image(systemName: forward ? "chevron.right" : "chevron.left")
                .frame(width: 25)
        }
        .buttonStyle(RemoteStyle())
        .accessibilityLabel(forward ? "Next overview card" : "Previous overview card")
        .accessibilityValue(slide.rawValue)
        .accessibilityIdentifier(forward ? "nextOverviewCard" : "previousOverviewCard")
    }

    private var canRotate: Bool {
        screen == .overview && detailSymbol == nil && !hold && !voiceOver && phase == .active &&
        !feed.state.holdsOldValues && canCycle && interval > 0
    }
    private func select(_ tab: Screen) {
        screen = tab
        detailSymbol = nil
        slide = .benchmarks
        viewGeneration += 1
    }

    private var statusColor: Color {
        switch feed.state { case .receiving: return Ink.mint; case .demo, .retrying: return Ink.amber; default: return Ink.muted }
    }

    private var feedIssues: [String] {
        feed.snapshot?.sources.filter { !["ok", "closed"].contains($0.value.status) }.keys.sorted() ?? []
    }

    private var footer: String {
        switch feed.state {
        case .demo: return "Sample session  ·  Open Server to connect your live feed"
        case .retrying: return "Server disconnected  ·  Retrying automatically"
        case .connecting: return "Connecting to the market server"
        case .paused: return "Connection paused"
        case .receiving:
            guard let s = feed.snapshot else { return "Waiting for observations" }
            if !feedIssues.isEmpty { return "Check feeds in Server  ·  " + feedIssues.map(\.capitalized).joined(separator: ", ") }
            return "Alpaca " + (s.session?.feedLabel ?? s.equityFeed.uppercased()) + "  /  Databento " + s.indexDataset
        }
    }
}

private struct NewYorkClock: View {
    var body: some View {
        TimelineView(.periodic(from: Date(timeIntervalSince1970: 0), by: 1)) { tick in
            HStack(spacing: 18) {
                VStack(alignment: .trailing, spacing: 2) {
                    Text("NEW YORK").font(.system(size: 22, weight: .semibold)).tracking(1)
                    Text(Format.clockDate(tick.date)).font(valueFont(23))
                }
                .foregroundStyle(Ink.muted)

                Text(Format.clockTime(tick.date))
                    .font(.system(size: 72, weight: .semibold).monospacedDigit())
                    .foregroundStyle(Ink.paper)
            }
            .fixedSize()
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
        }
    }
}
