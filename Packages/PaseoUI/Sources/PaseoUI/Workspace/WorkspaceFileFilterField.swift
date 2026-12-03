#if canImport(UIKit)
import SwiftUI

/// The Files page's name filter. It sits under the folder header on every folder page; while it
/// holds text the page shows workspace-wide matches instead of the folder. Escape clears it,
/// like upstream's `FileFilterField` (`clearOnEscape`).
struct WorkspaceFileFilterField: View {
    @Binding var text: String
    /// Owned by the page so opening a match can give the keyboard up.
    @FocusState.Binding var isFocused: Bool

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.small))
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
            TextField("Search files", text: $text)
                .font(.paseo(.callout))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onKeyPress(.escape) {
                    text = ""
                    return .handled
                }
                .focused($isFocused)
                .accessibilityLabel("Search files")
                .accessibilityIdentifier("files.filter")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.glyph(.small))
                        .foregroundStyle(Palette.tertiaryInk)
                        .frame(width: 44, height: 44)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
                .accessibilityIdentifier("files.filter.clear")
            }
        }
        .padding(.horizontal, Space.md)
        // A minimum, not a fixed height: the field's text grows with Dynamic Type.
        .frame(minHeight: 40)
        .background(Palette.chip, in: .rect(cornerRadius: Radius.sm))
        .padding(.horizontal, Space.sm)
        .padding(.vertical, Space.xs)
    }
}
#endif
