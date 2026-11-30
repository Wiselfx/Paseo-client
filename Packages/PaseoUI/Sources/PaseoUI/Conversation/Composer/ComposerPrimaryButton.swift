#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// Claude's composer button: a 36 pt circle in a 44 pt hit area whose content follows the
/// composer's state — voice, send, stop — with a symbol replace and a fill crossfade.
struct ComposerPrimaryButton: View {
    let state: ComposerPrimaryState
    let isEnabled: Bool
    let isMuted: Bool
    /// Voice mode's levels, drawn as five tiny bars while voice mode is live.
    let waveform: LiveWaveformBuffer?
    let reduceMotion: Bool
    let onTap: () -> Void
    let onQueue: (() -> Void)?

    /// Set when a long press already queued; the button's own tap must then not also send, and
    /// a long press whose finger leaves the circle leaves nothing behind.
    @State private var didLongPress = false

    var body: some View {
        Button(action: tap) {
            circle
        }
        .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
        .disabled(!isEnabled)
        .simultaneousGesture(queuesOnLongPress)
        .accessibilityLabel(label)
        .accessibilityHint(queueHint)
        .modifier(QueueAction(action: onQueue))
        .accessibilityIdentifier(identifier)
        // ⌘↩ means send and nothing else: in any other state the chord must not start voice mode
        // or stop the turn. A `nil` shortcut leaves the button's identity alone, so the pressed
        // state and the morph survive the change.
        .keyboardShortcut(returnShortcut)
    }

    /// The long-press alternative as a VoiceOver action, and only where queueing exists (a draft
    /// has nowhere to queue to).
    private struct QueueAction: ViewModifier {
        let action: (() -> Void)?

        func body(content: Content) -> some View {
            if let action {
                content.accessibilityAction(named: Text("Queue message")) { action() }
            } else {
                content
            }
        }
    }

    private var circle: some View {
        ZStack {
            Circle().fill(fill)
            content
        }
        .frame(width: ComposerMetrics.controlSize, height: ComposerMetrics.controlSize)
        .composerControlProbe("composer.primary.visual")
        .frame(width: ComposerMetrics.hitSize, height: ComposerMetrics.hitSize)
        .contentShape(.rect)
        .composerControlProbe("composer.primary.hit")
        .animation(Motion.feedback.resolved(reduceMotion: reduceMotion), value: state)
    }

    @ViewBuilder private var content: some View {
        if state == .voiceActive, let waveform {
            LiveWaveform(
                buffer: waveform, isActive: !isMuted, barCount: 5, barWidth: 2.5, barGap: 1.5,
                maxBarHeight: 14, tint: Palette.onAccent)
        } else {
            Image(systemName: symbol)
                .font(.glyph(.regular, weight: .semibold))
                .foregroundStyle(glyph)
                .contentTransition(.symbolEffect(.replace.downUp))
        }
    }

    /// `onEnded` fires when the 0.45 s elapses with the finger still down — `onChanged` fires on
    /// touch-down, which would queue every tap. The action runs while the finger is held, so its
    /// own haptic is the confirmation (`ChatController.queueDraft` plays `Haptics.medium()`), and
    /// the release that follows is swallowed here instead of sending twice.
    private var queuesOnLongPress: some Gesture {
        LongPressGesture(minimumDuration: 0.45)
            .onChanged { _ in
                // Touch-down: a press that queued and was then released outside the circle never
                // reaches the button's action, so the next tap must not be swallowed.
                didLongPress = false
                // Warm the generators on touch-down so the send's thump is not a frame late.
                Haptics.prepare()
            }
            .onEnded { _ in
                guard !didLongPress, let onQueue else { return }
                didLongPress = true
                onQueue()
            }
    }

    private var returnShortcut: KeyboardShortcut? {
        state == .send ? KeyboardShortcut(.return, modifiers: .command) : nil
    }

    private func tap() {
        if didLongPress {
            didLongPress = false
            return
        }
        onTap()
    }

    private var symbol: String {
        switch state {
        case .voice, .voiceActive: "waveform"
        case .unavailable, .send: "arrow.up"
        case .stop: "stop.fill"
        }
    }

    /// The accent is the send (Claude's send is the accent circle) and live voice. Idle voice and
    /// stop stay ink; unavailable is the neutral plate (E2 §2.3).
    private var fill: Color {
        switch state {
        case .send, .voiceActive: Palette.sendFill
        case .unavailable: Palette.chip
        case .voice, .stop: Palette.ink
        }
    }

    private var glyph: Color {
        switch state {
        case .unavailable: Palette.tertiaryInk
        case .send, .voiceActive: Palette.onAccent
        case .voice, .stop: Palette.background
        }
    }

    private var label: String {
        switch state {
        case .voice: "Enable Voice mode"
        case .unavailable, .send: "Send message"
        case .stop: "Stop response"
        case .voiceActive: isMuted ? "Unmute voice mode" : "Mute Voice mode"
        }
    }

    /// Names the long press where queueing exists, for VoiceOver and Voice Control users.
    private var queueHint: String {
        state == .send && onQueue != nil ? "Touch and hold to queue the message" : ""
    }

    private var identifier: String {
        switch state {
        case .voice, .voiceActive: "composer.voiceMode"
        case .unavailable, .send: "composer.send"
        case .stop: "composer.stop"
        }
    }
}
#endif
