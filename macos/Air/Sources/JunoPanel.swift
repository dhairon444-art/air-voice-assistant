import SwiftUI

/// The day at a glance: what's open and what's overdue. Top-right of the main window, and in the
/// compact panel. Monochrome; overdue is shown in bold, not colour.
struct DayPill: View {
    @ObservedObject var store = AssistantStore.shared
    var action: () -> Void = {}
    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Text(Date.now.formatted(.dateTime.weekday(.abbreviated).day()))
                Text("·").foregroundStyle(Mono.faint)
                Text("\(store.pending.count) open")
                if store.overdue.count > 0 {
                    Text("·").foregroundStyle(Mono.faint)
                    Text("\(store.overdue.count) overdue").fontWeight(.bold)
                }
            }
            .font(.system(size: 11.5, weight: .medium)).monospacedDigit()
            .foregroundStyle(Mono.text)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(Mono.raised))
            .overlay(Capsule().strokeBorder(Mono.line))
        }
        .buttonStyle(.plain)
        .help("Your day: open and overdue reminders")
    }
}

/// Juno without the main window: the presence, the last line, the day, and the few controls you need.
/// Shown when the notch island expands, and as the menu bar drop-down on Macs without a notch.
struct JunoCompactPanel: View {
    @EnvironmentObject var web: WebController
    let openJuno: () -> Void
    var onTyping: (Bool) -> Void = { _ in }
    @State private var text = ""
    @FocusState private var focused: Bool

    private var caption: String {
        if let r = web.turns.last(where: { $0.speaker == .aria }) { return r.text }
        return web.live ? web.state.title : "Say something, or type below."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(AssistantName.current).font(.system(size: 13, weight: .semibold))
                Text(web.live ? (web.micMuted ? "Mic muted" : web.state.title) : "Ready")
                    .font(.system(size: 12)).foregroundStyle(Mono.muted)
                Spacer()
                IslandEye()
                DayPill { openJuno() }
            }
            PresenceView(meter: web.meter, state: web.live ? (web.paused ? .paused : web.state) : .idle, form: .line, compact: true)
                .frame(height: 30)
            Text(caption)
                .font(.system(size: 12.5)).foregroundStyle(Mono.text)
                .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                MonoIconButton(symbol: web.live && !web.paused ? "pause.fill" : "play.fill",
                               help: web.live ? (web.paused ? "Resume" : "Pause") : "Talk") { web.orbAction() }
                MonoIconButton(symbol: web.micMuted ? "mic.slash.fill" : "mic.fill", on: web.micMuted,
                               help: web.micMuted ? "Unmute mic" : "Mute mic") { web.toggleMicMute() }
                MonoIconButton(symbol: web.voiceMuted ? "speaker.slash.fill" : "speaker.wave.2.fill", on: web.voiceMuted,
                               help: web.voiceMuted ? "Unmute voice" : "Mute voice") { web.toggleVoiceMute() }
                TextField("Type to \(AssistantName.current)", text: $text)
                    .textFieldStyle(.plain).font(.system(size: 12.5))
                    .focused($focused)
                    .onSubmit { web.sayOrStart(text); text = "" }
                    .padding(.horizontal, 10).frame(height: 26)
                    .background(Capsule().fill(Mono.raised))
                    .overlay(Capsule().strokeBorder(focused ? Mono.text.opacity(0.5) : Mono.line))
                    .onChange(of: focused) { _, f in onTyping(f) }
                MonoIconButton(symbol: "macwindow", help: "Open \(AssistantName.current)", action: openJuno)
                if web.live {
                    MonoIconButton(symbol: "stop.fill", help: "End conversation") { web.stop() }
                }
            }
        }
        .padding(14)
        .foregroundStyle(Mono.text)
    }
}

/// A round icon button with a tooltip (no labels, no colour): filled when on.
struct MonoIconButton: View {
    let symbol: String
    var on = false
    let help: String
    let action: () -> Void
    @State private var hover = false
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(on ? Mono.bg : Mono.text)
                .frame(width: 28, height: 26)
                .background(Capsule().fill(on ? Mono.text : (hover ? Mono.hover : Mono.raised)))
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
