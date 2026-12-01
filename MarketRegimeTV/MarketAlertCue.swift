import SwiftUI

struct PlayingAlert: Identifiable {
    let id: UUID
    let message: String
}

struct MarketAlertCue: View {
    let alert: PlayingAlert?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var highlight = false

    var body: some View {
        ZStack(alignment: .bottom) {
            if let alert {
                RoundedRectangle(cornerRadius: 22)
                    .strokeBorder(Ink.amber.opacity(reduceMotion ? 0.8 : highlight ? 1 : 0.45), lineWidth: 8)
                    .padding(26)
                HStack(alignment: .top, spacing: 16) {
                    Image(systemName: "waveform").foregroundStyle(Ink.amber)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Market alert").font(.system(size: 25, weight: .bold)).foregroundStyle(Ink.amber)
                        Text(alert.message).font(.system(size: 32, weight: .semibold)).foregroundStyle(Ink.paper)
                    }
                }
                .padding(.horizontal, 24).padding(.vertical, 16)
                .background(Ink.background, in: RoundedRectangle(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Ink.amber, lineWidth: 2) }
                .frame(maxWidth: 1460).padding(.horizontal, 55).padding(.bottom, 140)
                .accessibilityElement(children: .combine)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
        .task(id: alert?.id) {
            highlight = false
            guard alert != nil, !reduceMotion else { return }
            withAnimation(.easeOut(duration: 0.4)) { highlight = true }
            do { try await Task.sleep(for: .milliseconds(600)) } catch { return }
            withAnimation(.easeInOut(duration: 0.8)) { highlight = false }
        }
    }
}
