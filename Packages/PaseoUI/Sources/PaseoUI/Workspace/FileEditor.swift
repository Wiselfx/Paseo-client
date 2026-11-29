#if canImport(UIKit)
import SwiftUI

/// A plain monospaced TextEditor, deliberately without syntax highlighting.
///
/// The text arrives as a binding that this view alone reads, and the unsaved-edits flag is
/// written back from here, so a keystroke re-evaluates this view and not the whole file viewer.
///
/// Find in an editable file (RC27) uses the system find navigator, which owns query, matching,
/// selection and scrolling for `TextEditor`; the floating magnifier is its entry point on a
/// touch device, where the web's ⌘F does not exist.
struct FileEditor: View {
    @Binding var text: String
    /// The version of the file the edits are measured against.
    let baseline: String
    @Binding var isDirty: Bool

    @State private var isFinding = false

    var body: some View {
        TextEditor(text: $text)
            .font(.paseo(.codeSmall))
            .scrollContentBackground(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Palette.codeSurface)
            .accessibilityLabel("Edit file contents")
            .findNavigator(isPresented: $isFinding)
            .overlay(alignment: .bottomTrailing) {
                if !isFinding {
                    findButton
                }
            }
            .onChange(of: text) { updateDirty() }
            .onChange(of: baseline) { updateDirty() }
    }

    private var findButton: some View {
        Button {
            isFinding = true
        } label: {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.regular))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 40, height: 40)
                .background(Palette.panel, in: .circle)
                .overlay {
                    Circle().strokeBorder(Palette.tertiaryInk.opacity(0.2))
                }
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .padding(Space.md)
        .accessibilityLabel("Find in file")
        .accessibilityIdentifier("fileFind.open")
    }

    private func updateDirty() {
        let dirty = text != baseline
        if isDirty != dirty { isDirty = dirty }
    }
}
#endif
