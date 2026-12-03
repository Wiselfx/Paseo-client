#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One forge search result: its kind glyph, number and title, labels, and the checkmark for an
/// item already in the tray.
struct ForgeSearchResultRow: View {
    let item: ForgeSearchItem
    let selected: Bool
    let onPick: (ForgeSearchItem) -> Void

    var body: some View {
        Button {
            onPick(item)
        } label: {
            HStack(spacing: 10) {
                Image(
                    systemName: item.kind == .changeRequest
                        ? "arrow.triangle.branch" : "exclamationmark.circle"
                )
                .font(.glyph(.regular))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 24)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(Self.title(item))
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if !item.labels.isEmpty {
                        Text(item.labels.joined(separator: " · "))
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.tertiaryInk)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(Palette.ink)
                        .accessibilityLabel("Selected")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(.rect)
        }
        .buttonStyle(.paseoRow)
        .accessibilityLabel("\(item.title), select")
        .accessibilityValue(selected ? "Selected" : "")
    }

    private static func title(_ item: ForgeSearchItem) -> String {
        guard let number = item.number else { return item.title }
        return "#\(number) \(item.title)"
    }
}
#endif
