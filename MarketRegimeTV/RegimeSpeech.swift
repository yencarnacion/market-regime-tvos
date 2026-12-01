import SwiftUI
import AVFoundation

struct AlertGate {
    private var connection:String?
    private var seen:String?
    mutating func accept(_ event:SpokenEvent?, active:Bool, address:String, now:Date)->Bool {
        guard active else {connection=nil;seen=nil;return false}
        guard connection==address else {connection=address;seen=event?.id;return false}
        guard let event, seen != event.id else{return false}
        seen=event.id
        return (0..<75).contains(now.timeIntervalSince(event.at))
    }
}

enum DashboardAudioSession {
    static func activate() throws {
        let audio = AVAudioSession.sharedInstance()
        // Keep the stream's HDMI route active when a spoken alert starts.
        if audio.category != .playback || audio.mode != .moviePlayback {
            try audio.setCategory(.playback, mode: .moviePlayback)
        }
        try audio.setActive(true)
    }
}

private actor PlaybackSession {
    private var owner:UUID?
    private var playing:AVAudioPlayer?
    func play(_ data:Data,id:UUID,delegate:AVAudioPlayerDelegate) throws -> AVAudioPlayer {
        try DashboardAudioSession.activate()
        owner=id
        let player=try AVAudioPlayer(data:data)
        player.delegate=delegate
        guard player.play() else {throw URLError(.cannotDecodeContentData)}
        playing=player
        return player
    }
    func deactivate(_ id:UUID) {
        guard owner==id else{return}
        playing?.stop();playing=nil
        // The RTSP player can still be using the shared audio session.
        owner=nil
    }
}

@MainActor
final class RegimeSpeech: NSObject, ObservableObject, AVAudioPlayerDelegate {
    static let defaultURL = "http://10.17.17.99:9084/v1/audio/speech"
    static let defaultVoice = "af_heart"
    static func isEnglishVoice(_ name: String) -> Bool {
        ["af_", "am_", "bf_", "bm_"].contains { name.hasPrefix($0) }
    }
    @Published private(set) var status="Ready"
    @Published private(set) var playingAlert: PlayingAlert?
    private var gate=AlertGate()
    private var spike = VIXSpikeDetector()
    private var sourceAddress: String?
    private var pending: [(text: String, at: Date)] = []
    private let playback=PlaybackSession()
    private let session:URLSession
    init(session:URLSession = .shared) {self.session=session; super.init()}
    private var player:AVAudioPlayer?
    private var request:Task<Void,Never>?
    private var token=UUID()
    func observe(_ event: SpokenEvent?, vix: Quote? = nil, active: Bool, address: String) async {
        let now = Date()
        let accepted = gate.accept(event, active: active, address: address, now: now)
        if sourceAddress != address || !active {
            spike = VIXSpikeDetector()
            stop()
            sourceAddress = active ? address : nil
        }
        guard active else { return }
        let messages = [spike.observe(vix, now: now), accepted ? event?.englishText : nil].compactMap { $0 }
        guard !messages.isEmpty else { return }
        let message = messages.joined(separator: " ")
        if request == nil { speak(message) }
        else { pending.append((message, now)) }
    }
    private func finish(_ result: String) {
        let waiting = pending.filter { Date().timeIntervalSince($0.at) < 75 }
        stop()
        status = result
        if !waiting.isEmpty { speak(waiting.map(\.text).joined(separator: " ")) }
    }
    func stop() {
        pending.removeAll()
        status = "Ready"
        let previous=token
        token=UUID()
        request?.cancel()
        request=nil
        Task { await playback.deactivate(previous) }
        player=nil
        playingAlert=nil
    }
    func speak(_ message:String) {
        stop()
        let generation=token
        let urlText=UserDefaults.standard.string(forKey:"kokoroSpeechURL") ?? Self.defaultURL
        let voice=UserDefaults.standard.string(forKey:"kokoroVoice") ?? Self.defaultVoice
        guard Self.isEnglishVoice(voice) else { status="Enter an English Kokoro voice";return }
        guard let url=URL(string:urlText),["http","https"].contains(url.scheme?.lowercased() ?? ""),url.host != nil else{status="Enter a valid speech endpoint";return}
        status="Requesting audio"
        request=Task {
            do {
                var request=URLRequest(url:url,timeoutInterval:15)
                request.httpMethod="POST"
                request.setValue("application/json",forHTTPHeaderField:"Content-Type")
                request.httpBody=try JSONEncoder().encode(["model":"kokoro","voice":voice,"input":message,"response_format":"wav"])
                let (bytes,response)=try await self.session.data(for:request)
                guard token==generation, !Task.isCancelled else{return}
                guard let http=response as? HTTPURLResponse,(200..<300).contains(http.statusCode) else{throw URLError(.badServerResponse)}
                let audio=try await playback.play(bytes,id:generation,delegate:self)
                guard token==generation && !Task.isCancelled else {await playback.deactivate(generation);return}
                player=audio
                playingAlert = PlayingAlert(id: generation, message: message)
                status="Speaking"
            } catch {
                if token==generation && !Task.isCancelled {finish("Audio unavailable · check URL and voice")}
            }
        }
    }
    nonisolated func audioPlayerDidFinishPlaying(_ player:AVAudioPlayer,successfully flag:Bool) {
        Task { @MainActor in
            if self.player===player {self.finish(flag ? "Ready" : "Playback failed")}
        }
    }
}

struct VoiceSettings:View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var speech:RegimeSpeech
    @AppStorage("speakRegime") private var enabled=true
    @AppStorage("kokoroSpeechURL") private var endpoint=RegimeSpeech.defaultURL
    @AppStorage("kokoroVoice") private var voice=RegimeSpeech.defaultVoice
    var body:some View {
        VStack(alignment:.leading,spacing:25){
            Text("Market voice alerts").font(.system(size:48,weight:.semibold))
            Toggle("Announce regime changes and rapid VIX moves in English",isOn:$enabled)
            Text("Kokoro speech endpoint").font(.headline)
            TextField("http://host:port/v1/audio/speech",text:$endpoint).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            Text("English Kokoro voice").font(.headline)
            TextField(RegimeSpeech.defaultVoice,text:$voice).textInputAutocapitalization(.never).autocorrectionDisabled()
            HStack(spacing:24) {
                Button("Test voice"){speech.speak("Voice test. Market regime alerts are in English. Market times are in New York time.")}
                Button("Done"){dismiss()}
                Text(speech.status).font(.system(size:25)).foregroundStyle(Ink.muted)
            }
        }.padding(60).frame(maxWidth:1200)
            .overlay { MarketAlertCue(alert: speech.playingAlert) }
    }
}
