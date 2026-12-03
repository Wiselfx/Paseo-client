#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Name + command editor for one script. The sheet chrome owns Close/Save; the caller decides
/// what saving means and dismisses.
struct ScriptEditSheet: View {
    @State private var script: ProjectScriptDraft
    private let initialScript: ProjectScriptDraft
    var onSave: (ProjectScriptDraft) -> Void
    var onCancel: () -> Void

    init(
        script: ProjectScriptDraft,
        onSave: @escaping (ProjectScriptDraft) -> Void,
        onCancel: @escaping () -> Void
    ) {
        _script = State(initialValue: script)
        initialScript = script
        self.onSave = onSave
        self.onCancel = onCancel
    }

    private var canSave: Bool {
        !script.name.trimmingCharacters(in: .whitespaces).isEmpty
            && !script.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var isChanged: Bool { script != initialScript }

    /// The title follows what the sheet opened with, not the draft's current text, so it does
    /// not relabel itself while the person types.
    private var title: String {
        initialScript.name.isEmpty && initialScript.command.isEmpty ? "New script" : "Script"
    }

    var body: some View {
        SheetScaffold(
            title, detents: .mediumLarge,
            confirm: SheetConfirm("Save", isEnabled: canSave) { save() },
            onClose: onCancel
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    field(title: "Name", text: $script.name, placeholder: "start-ios")
                    field(title: "Command", text: $script.command, placeholder: "npm run dev")
                }
                .padding(.horizontal, Space.lg)
                .padding(.top, Space.sm)
            }
            .scrollIndicators(.hidden)
            .sheetDirty(isChanged)
        }
    }

    private func save() {
        guard canSave else { return }
        var saved = script
        saved.name = saved.name.trimmingCharacters(in: .whitespaces)
        onSave(saved)
        Haptics.light()
    }

    private func field(title: String, text: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
            TextField(
                title, text: text,
                prompt: Text(placeholder).foregroundStyle(Palette.tertiaryInk)
            )
            .font(.paseo(.code))
            .foregroundStyle(Palette.ink)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .padding(.horizontal, 14)
            .padding(.vertical, Space.md)
            .frame(minHeight: 48)
            .background(Palette.chip, in: .rect(cornerRadius: Radius.md))
        }
    }
}
#endif
