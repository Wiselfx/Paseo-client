#if canImport(UIKit)
import SwiftUI

/// The disclosure row the previous releases hide behind: "Older models (N)", collapsed by default
/// (upstream 9815d68f3b). Its chevron turns as it opens; the folded rows carry the "Older" tag.
struct ModelPickerFoldRow: View {
    let count: Int
    @Binding var expanded: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RowGroup {
            Button {
                withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
                    expanded.toggle()
                }
            } label: {
                HStack(spacing: Space.md) {
                    Text("Older models (\(count))")
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.secondaryInk)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.down")
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(Palette.tertiaryInk)
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                        .accessibilityHidden(true)
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.md)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            .buttonStyle(.paseoRow)
            .accessibilityLabel("Older models (\(count))")
            .accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("model.olderModels")
        }
        .padding(.horizontal, Space.lg)
    }
}
#endif
