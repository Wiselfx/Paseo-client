#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Upstream's `MetadataInstructionsSheet`: the host-wide text added to generated workspace
/// titles, branch names, commit messages and pull request drafts. Save sends `instructions`
/// alone, so the configured metadata model survives; a blank draft clears the saved text
/// (the daemon drops the key).
struct MetadataInstructionsSheet: View {
    let hostSettings: HostSettingsStore
    private let savedInstructions: String

    @Environment(\.dismiss) private var dismiss
    @State private var draft: String
    @State private var saving = false
    @State private var saveError: String?
    @FocusState private var focused: Bool

    init(hostSettings: HostSettingsStore, instructions: String) {
        self.hostSettings = hostSettings
        self.savedInstructions = instructions
        _draft = State(initialValue: instructions)
    }

    var body: some View {
        SheetScaffold(
            "Instructions",
            detents: .mediumLarge,
            confirm: SheetConfirm(
                "Save", isEnabled: canSave, isWorking: saving,
                identifier: "settings.metadata.instructions.save"
            ) { save() }
        ) {
            VStack(alignment: .leading, spacing: Space.lg) {
                Text("Applied to all generated metadata on this host")
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                TextField(
                    "Example: Write in Simplified Chinese. Keep phrasing consistent across titles and commits. Do not use em dashes.",
                    text: $draft,
                    axis: .vertical
                )
                .font(.paseo(.codeSmall))
                .lineLimit(4...12)
                .padding(Space.md)
                .background(Palette.background.opacity(0.55), in: .rect(cornerRadius: Radius.md))
                .focused($focused)
                .disabled(saving)
                .accessibilityLabel("Instructions")
                .accessibilityIdentifier("settings.metadata.instructions.input")
                if let saveError {
                    Text(saveError)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.failureInk)
                }
            }
            .padding(.horizontal, Space.xl)
            .padding(.top, Space.md)
            .sheetDirty(isDirty)
            .onChange(of: draft) { _, _ in saveError = nil }
        }
        .task { focused = true }
    }

    /// The daemon trims instructions, so compare the trimmed draft with the saved value.
    private var normalizedDraft: String {
        draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isDirty: Bool { normalizedDraft != savedInstructions }

    private var canSave: Bool { isDirty && !saving }

    private func save() {
        saving = true
        saveError = nil
        let instructions = normalizedDraft
        Task {
            var patch = DaemonConfigPatch()
            patch.metadataGeneration = .init(instructions: instructions)
            let saved = await hostSettings.save(patch)
            saving = false
            if saved {
                Haptics.success()
                dismiss()
            } else {
                saveError = hostSettings.error ?? "Unable to update metadata generation"
            }
        }
    }
}
#endif
