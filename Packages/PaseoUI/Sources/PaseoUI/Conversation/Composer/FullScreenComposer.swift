#if canImport(UIKit)
import SwiftUI
import PaseoStore

/// M8b: the full-height draft editor for long drafts. Shares the composer's draft binding; same
/// Sans as the composer at 17 pt. Done keeps the draft; Send sends it.
struct FullScreenComposer: View {
    @Binding var draft: String
    let isRunning: Bool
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


    private var trimmedEmpty: Bool {
        draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        // A system navigation bar, not a hand-built one: it takes Liquid Glass and the scroll-edge
        // treatment, moves with the window on iPhone Duo, and grows with Dynamic Type.
        NavigationStack {
            TextEditor(text: $draft)
                .font(.paseo(.body))
                .foregroundStyle(Palette.ink)
                .tint(Palette.accentInk)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 10)
                .padding(.top, 8)
                .focused($focused)
                .accessibilityIdentifier("composer.fullscreen.editor")
                .background(Palette.background.ignoresSafeArea())
                .navigationTitle("Message")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    // Done keeps the draft; Send sends it.
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Done", systemImage: "checkmark", action: dismissKeepingDraft)
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(
                            isRunning ? "Send and steer" : "Send", systemImage: "arrow.up",
                            action: sendAndDismiss
                        )
                        .disabled(trimmedEmpty)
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
