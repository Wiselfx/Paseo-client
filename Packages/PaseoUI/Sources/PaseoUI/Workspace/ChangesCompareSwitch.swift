#if canImport(UIKit)
import SwiftUI

/// The diff scope menu: All changes, Uncommitted or Committed. Upstream's `DiffModeMenu`
/// (`app/src/git/diff-pane.tsx:283-353`) is a dropdown of the same three scopes; a menu keeps the
/// labels readable at every Dynamic Type size where a three-segment chip would clip.
/// Only offered when the status carries a base ref; `showsAll` is false on daemons that cannot
/// diff the whole branch.
struct ChangesCompareSwitch: View {
    @Binding var compare: ChangesCompare
    /// Whether this daemon can express the all-changes comparison (`checkoutDiffAll`, or the
    /// modern diff pipeline).
    let showsAll: Bool

    var body: some View {
        Menu {
            if showsAll {
                scope(.all)
                Divider()
            }
            scope(.uncommitted)
            Divider()
            scope(.base)
        } label: {
            trigger
        }
        .accessibilityLabel("Diff mode")
        .accessibilityValue(compare.title)
    }

    private var trigger: some View {
        HStack(spacing: 6) {
            Text(compare.title)
                .font(.paseo(.footnote, weight: .medium))
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.glyph(.small, weight: .semibold))
                .foregroundStyle(Palette.tertiaryInk)
        }
        .foregroundStyle(Palette.secondaryInk)
        .padding(.horizontal, 14)
        .frame(minHeight: 36)
        .background(Palette.chip, in: .capsule)
        .padding(.vertical, Space.xs)
        .contentShape(.rect)
    }

    private func scope(_ value: ChangesCompare) -> some View {
        Button {
            select(value)
        } label: {
            if compare == value {
                Label(value.title, systemImage: "checkmark")
            } else {
                Text(value.title)
            }
        }
    }

    private func select(_ value: ChangesCompare) {
        guard compare != value else { return }
        compare = value
    }
}
#endif
