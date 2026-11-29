#if canImport(UIKit)
import SwiftUI

/// The model picker's search field. It mirrors upstream's `SearchField` inside `SheetSearchDock`
/// (`packages/app/src/components/mobile-model-page.tsx`): a leading glyph, a lowercase-only query,
/// and its own clear button. It never takes focus by itself, so opening the model page leaves the
/// keyboard down until the person taps the field.
struct ModelPickerSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: Space.sm) {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.small))
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
            TextField(
                "Search models",
                text: $text,
                prompt: Text("Search models...").foregroundStyle(Palette.secondaryInk)
            )
            .font(.paseo(.callout))
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
            .submitLabel(.search)
            .accessibilityIdentifier("model.search")
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.glyph(.small))
                        .foregroundStyle(Palette.tertiaryInk)
                        .frame(width: Metrics.hitSize, height: Metrics.hitSize)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, Space.md)
        // A minimum, not a fixed height: the field's text grows with Dynamic Type.
        .frame(minHeight: Metrics.hitSize)
        .background(Palette.chip, in: .rect(cornerRadius: Radius.md))
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.sm)
    }
}
#endif
