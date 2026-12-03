#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One terminal chip's content: the status dot and the name, with the selected chip's still
/// per-chip capsule drawn behind them. It is its own type so the chip's dense button body — the
/// context menu, the bulk-close actions and the probe — stays type-checkable.
struct TerminalChipLabel: View {
    let terminal: TerminalInfo
    let isSelected: Bool
    let dotState: StatusDot.State

    var body: some View {
        HStack(spacing: Space.sm) {
            StatusDot(dotState)
            // One weight in both states: a heavier selected label would widen the chip, so every
            // chip after it would shift while the selection changes. Ink and the capsule carry the
            // selection.
            Text(terminal.displayName)
                .font(.paseo(.footnote))
                .foregroundStyle(isSelected ? Palette.ink : Palette.secondaryInk)
                .lineLimit(1)
                .truncationMode(.middle)
                // A long renamed terminal must not widen its chip past the rail.
                .frame(maxWidth: 180, alignment: .leading)
        }
        .padding(.horizontal, Space.md)
        .frame(minHeight: TerminalChrome.chipVisualHeight)
        .background {
            // A plain per-chip fill, drawn with the label: no shared geometry, no glass, no
            // composited selection layer to soften the title.
            if isSelected {
                Capsule(style: .continuous)
                    .fill(Palette.chip)
            }
        }
        .padding(.vertical, (TerminalChrome.hit - TerminalChrome.chipVisualHeight) / 2)
        .contentShape(.rect)
    }
}
#endif
