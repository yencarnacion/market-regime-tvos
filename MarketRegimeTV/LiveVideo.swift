import SwiftUI
import UIKit
import KSPlayer

@MainActor
final class LiveVideo: ObservableObject {
    private static let streamURL = URL(string: "rtsp://10.17.17.207:554/main/av")!
    @Published private(set) var status: String? = "Connecting to video"
    let surface = UIView()
    private var player: KSMEPlayer?
    private var muted = true

    init() {
        surface.backgroundColor = .black
        surface.clipsToBounds = true
    }

    func setMuted(_ value: Bool) {
        muted = value
        // This mixer belongs to the live feed. Kokoro has its own player.
        player?.isMuted = value
    }

    func monitor() async {
        var delay = 2
        while !Task.isCancelled {
            let options = KSOptions()
            options.formatContextOptions["rtsp_transport"] = "tcp"
            options.formatContextOptions["timeout"] = 6_000_000
            options.preferredForwardBufferDuration = 1
            options.maxBufferDuration = 6
            options.registerRemoteControll = false
            let current = KSMEPlayer(url: Self.streamURL, options: options)
            player = current
            current.isMuted = muted
            current.contentMode = .scaleAspectFit
            if let view = current.view {
                view.frame = surface.bounds
                view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                surface.addSubview(view)
            }
            current.prepareToPlay()
            current.play()

            var position = current.currentPlaybackTime
            var lastProgress = ContinuousClock.now
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(1))
                    guard player === current else { break }
                    if current.currentPlaybackTime != position && current.loadState == .playable {
                        position = current.currentPlaybackTime
                        lastProgress = .now
                        if status != nil {
                            current.isMuted = muted
                            status = nil
                            delay = 2
                        }
                    }
                    if current.playbackState == .finished || current.playbackState == .stopped ||
                        lastProgress.duration(to: .now) > .seconds(15) { break }
                }
            } catch { /* Scene or visibility change. */ }
            current.isMuted = true
            current.shutdown()
            current.view?.removeFromSuperview()
            guard player === current else { return }
            player = nil
            status = Task.isCancelled ? "Connecting to video" : "Video offline · reconnecting"
            if Task.isCancelled { return }
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            delay = min(delay * 2, 16)
        }
    }
}

private struct VideoSurface: UIViewRepresentable {
    let surface: UIView

    func makeUIView(context: Context) -> UIView { surface }
    func updateUIView(_ uiView: UIView, context: Context) {}
}

struct VideoMuteLabel: View {
    let muted: Bool
    var insideVideoPanel = false

    var body: some View {
        let action = muted ? "Unmute" : "Mute"
        Label(insideVideoPanel ? action : action + " video",
              systemImage: muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
            .fixedSize()
            .accessibilityLabel(action + " video")
    }
}

struct LiveVideoPanel: View {
    @ObservedObject var video: LiveVideo
    @Binding var muted: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Circle().fill(video.status == nil ? Ink.mint : Ink.amber).frame(width: 11, height: 11)
                Text("Live video").font(.system(size: 32, weight: .semibold))
                Spacer()
                Button { muted.toggle() } label: { VideoMuteLabel(muted: muted, insideVideoPanel: true) }
                    .buttonStyle(RemoteStyle()).accessibilityIdentifier("videoMute")
            }
            Color.black.frame(maxWidth: .infinity).frame(height: 274.5)
                .overlay { VideoSurface(surface: video.surface).allowsHitTesting(false) }
                .overlay {
                    if let status = video.status {
                        ZStack {
                            Color.black
                            Text(status).font(.system(size: 24, weight: .medium)).foregroundStyle(Ink.muted)
                        }
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(video.status ?? "Live video playing")
        }.modifier(Surface(inset: 16))
    }
}
