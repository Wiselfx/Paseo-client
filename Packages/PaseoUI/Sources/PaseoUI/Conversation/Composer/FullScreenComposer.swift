#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// M8b: the full-height draft editor for long drafts. Shares the composer's draft binding; same
/// Sans as the composer at 17 pt. Done keeps the draft; Send sends it.
///
/// CP41 (absorbs DV14): the full-screen chrome carries the composer's dictation mic and its
/// voice-mode entry. Both **leave full screen before they start** — upstream `input.tsx`
/// `startDictationIfAvailableImpl` and `toggleRealtimeVoiceImpl` call `exitFullscreen()` first —
/// because the dictation overlay and the voice bar live on the inline card, so the control that
/// was chosen is on screen when it starts. `VoiceControls` is built by `ComposerView`, which owns
/// the start and runs it from the cover's `onDismiss`.
struct FullScreenComposer: View {
    /// The inline composer's dictation and voice-mode entry, surfaced in the full-screen chrome.
    /// A host that has neither (a preview) leaves it empty and gets Done and Send only.
    struct VoiceControls {
        /// The dictation mic is offered. The inline composer hides it while realtime voice owns
        /// the mic (a second capture owner would take the session from under the lane).
        var showsMic = false
        var isDictating = false
        var onStopDictation: () -> Void = {}
        /// Leaves full screen; `ComposerView` starts dictation from the cover's `onDismiss`.
        var onRequestDictation: () -> Void = {}
        /// Voice mode can start: the host offers it, the draft is empty, no turn is running.
        var showsVoiceEntry = false
        var onRequestVoice: () -> Void = {}
    }

    @Binding var draft: String
    let isRunning: Bool
    /// The inline card's send rule: something to send (text or a finished attachment) and no
    /// upload in flight. The cover sends through the same gate, so an attachments-only message
    /// sends from here too.
    let canSend: Bool
    /// The inline field's placeholder, so the full-screen hint names the same commands.
    let placeholder: String
    var voiceControls = VoiceControls()
    /// The composer's hardware chords (CP6), so they work while this cover is up. Each closes
    /// the cover first: upstream exits fullscreen before running the action
    /// (`composer/input/input.tsx:988` voice, `:1014` dictation), and the caller presents the
    /// picker only after this cover is gone.
    var onToggleModel: () -> Void = {}
    var onCycleEffort: () -> Void = {}
    var onCycleMode: () -> Void = {}
    var onToggleDictation: () -> Void = {}
    var onToggleVoice: () -> Void = {}
    let onSend: () -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    var body: some View {
        // A system navigation bar, not a hand-built one: it takes Liquid Glass and the scroll-edge
        // treatment, moves with the window on iPhone Duo, and grows with Dynamic Type.
        NavigationStack {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $draft)
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                    .tint(Palette.accentInk)
                    .scrollContentBackground(.hidden)
                    .focused($focused)
                    .accessibilityLabel("Message")
                    .accessibilityIdentifier("composer.fullscreen.editor")
                // The inline field names itself with its placeholder; a TextEditor has none, so
                // the same hint is drawn over it until the draft has text. It never takes a tap:
                // the editor under it must own the first one.
                if draft.isEmpty {
                    Text(placeholder)
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.secondaryInk)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("Message")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // Done keeps the draft, so it confirms rather than cancels.
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", systemImage: "checkmark", action: dismissKeepingDraft)
                }
                // The mic and the voice entry sit next to Send on the text rail's trailing
                // edge. They are toolbar items, not a hand-built row, so they survive the
                // keyboard, Dynamic Type and the window. The group keeps Send's confirming
                // role (`.confirmationAction`) while declaration order keeps it trailing and
                // adjacent; iPhone Duo's vertical bar arranges by role, not by side.
                ToolbarItemGroup(placement: .confirmationAction) {
                    if voiceControls.showsMic {
                        micButton
                    }
                    if voiceControls.showsVoiceEntry {
                        voiceEntryButton
                    }
                    Button(
                        isRunning ? "Send and steer" : "Send", systemImage: "arrow.up",
                        action: sendAndDismiss
                    )
                    .disabled(!canSend)
                    .accessibilityIdentifier("composer.fullscreen.send")
                }
            }
        }
        .foregroundStyle(Palette.ink)
        // Zero-size, invisible buttons: their only job is to register the chords with the
        // presented cover, which is the responder surface while it is up. The text editor is a
        // different view from the composer's `ComposerUITextView`, so it needs its own host.
        .background { shortcutCommands }
        .onAppear { focused = true }
    }

    /// Upstream `handleVoicePress`: an active dictation stops in place; otherwise the mic leaves
    /// full screen and starts dictation under the cover (`startDictationIfAvailableImpl`).
    private var micButton: some View {
        Button(
            voiceControls.isDictating ? "Stop dictation" : "Dictate",
            systemImage: voiceControls.isDictating ? "mic.fill" : "mic"
        ) {
            if voiceControls.isDictating {
                voiceControls.onStopDictation()
            } else {
                voiceControls.onRequestDictation()
                dismiss()
            }
        }
        .accessibilityIdentifier("composer.fullscreen.dictate")
    }

    /// The inline composer's trailing voice entry (its primary disc while the draft is empty).
    /// Starting voice leaves full screen first, like the mic: the voice bar is on the inline card.
    private var voiceEntryButton: some View {
        Button("Enable Voice mode", systemImage: "waveform") {
            voiceControls.onRequestVoice()
            dismiss()
        }
        .accessibilityIdentifier("composer.fullscreen.voice")
    }

    private var shortcutCommands: some View {
        ZStack {
            Button("Toggle model picker", action: onToggleModel)
                .keyboardShortcut("/", modifiers: .command)
            Button("Cycle effort", action: onCycleEffort)
                .keyboardShortcut("/", modifiers: [.command, .shift])
            Button("Cycle agent mode", action: onCycleMode)
                .keyboardShortcut(.tab, modifiers: .shift)
            Button("Start/stop dictation", action: onToggleDictation)
                .keyboardShortcut("d", modifiers: .command)
            Button("Toggle voice mode", action: onToggleVoice)
                .keyboardShortcut("d", modifiers: [.command, .shift])
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }

    private func sendAndDismiss() {
        onSend()
        dismiss()
    }

    private func dismissKeepingDraft() {
        dismiss()
    }
}
#endif
