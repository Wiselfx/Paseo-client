#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The chip's frame for the simulator harness. Inert in production: `active` stays false, so no
/// geometry observer is installed and nothing is evaluated. The harness turns it on before hosting
/// the bar, which is the only way to read where a chip actually landed inside the scrolling rail.
enum TerminalChipProbe {
    nonisolated(unsafe) static var active = false
    nonisolated(unsafe) static var frames: [String: CGRect] = [:]

    static func report(_ id: String, _ frame: CGRect) {
        frames[id] = frame
    }
}

/// One terminal's tab in the chip bar: a status dot and the name, with copy ID, rename, bulk close
/// and close in the context menu. The dot only says "something happened" through colour and a
/// pulse, so the chip also speaks the state as its accessibility value.
///
/// The selected chip carries a **solid, still** `Palette.chip` capsule. It used to be Liquid Glass,
/// and then a capsule animated with `matchedGeometryEffect`; both render the focused label through
/// a compositing path (a refracting glass backdrop, a geometry-matched layer), and the focused
/// tab's title read soft on device. A plain per-chip fill is drawn with the label, so the title is
/// the same crisp text in both states and at every Dynamic Type size.
///
/// `index` and `count` place the chip in the rail for the bulk close entries: closing before is
/// disabled on the first chip, closing after on the last, and closing others when it is the only
/// one (upstream `buildWorkspaceTabMenuEntries` disabled states).
struct TerminalChip: View {
    let terminal: TerminalInfo
    let index: Int
    let count: Int
    let isSelected: Bool
    let dotState: StatusDot.State
    let onSelect: () -> Void
    let onCopyID: () -> Void
    let onRename: () -> Void
    let onClose: () -> Void
    let onBulkClose: (TerminalBulkClose.Placement) -> Void

    private var canCloseBefore: Bool { index > 0 }
    private var canCloseAfter: Bool { index < count - 1 }
    private var canCloseOthers: Bool { count > 1 }

    private var statusText: LocalizedStringKey {
        switch dotState {
        case .attention: "Needs input"
        case .running: "Running"
        case .unread: "New output"
        case .failed: "Failed"
        case .idle: "Idle"
        }
    }

    var body: some View {
        Button(action: select) {
            HStack(spacing: Space.sm) {
                StatusDot(dotState)
                // One weight in both states: a heavier selected label would widen the chip, so
                // every chip after it would shift while the selection changes. Ink and the capsule
                // carry the selection.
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
        .buttonStyle(TerminalChipPressStyle())
        .background {
            if TerminalChipProbe.active {
                Color.clear
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { frame in
                        TerminalChipProbe.report(terminal.id, frame)
                    }
            }
        }
        .accessibilityLabel("Terminal \(terminal.displayName)")
        .accessibilityValue(statusText)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .accessibilityAction(named: "Copy terminal ID", onCopyID)
        .accessibilityAction(named: "Rename", onRename)
        .accessibilityAction(named: "Close", onClose)
        .contextMenu {
            Button("Copy terminal ID", systemImage: "doc.on.doc", action: onCopyID)
            Button("Rename…", systemImage: "pencil", action: onRename)
            Divider()
            Button("Close tabs to the left", systemImage: "arrow.left.to.line") {
                onBulkClose(.before)
            }
            .disabled(!canCloseBefore)
            Button("Close tabs to the right", systemImage: "arrow.right.to.line") {
                onBulkClose(.after)
            }
            .disabled(!canCloseAfter)
            Button("Close other tabs", systemImage: "rectangle.stack.badge.minus") {
                onBulkClose(.others)
            }
            .disabled(!canCloseOthers)
            Divider()
            Button("Close", systemImage: "xmark", role: .destructive, action: onClose)
        }
    }

    private func select() {
        guard !isSelected else { return }
        Haptics.selection()
        onSelect()
    }
}
#endif
