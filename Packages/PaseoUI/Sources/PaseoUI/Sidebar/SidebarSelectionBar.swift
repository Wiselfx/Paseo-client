#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The persistent select-mode bar (SA15): how many workspaces are checked, the bulk archive
/// button, and the way out. Upstream shows the same row inside its sidebar toast region.
struct SidebarSelectionBar: View {
    let count: Int
    let isArchiving: Bool
    let onArchive: () -> Void
    let onExit: () -> Void

    var body: some View {
        // At accessibility sizes the one-line row can't hold the count next to the buttons;
        // stack them instead of truncating the count (upstream wraps the same row).
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Space.sm) {
                countLabel
                Spacer(minLength: Space.sm)
                actions
            }
            VStack(alignment: .leading, spacing: Space.sm) {
                countLabel
                HStack(spacing: Space.sm) {
                    Spacer(minLength: 0)
                    actions
                }
            }
        }
        // The chosen candidate fills the bar; the card spans the sidebar width either way.
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.sm)
        .background(Palette.panel, in: .rect(cornerRadius: Radius.md))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md)
                .strokeBorder(Palette.cardBorder, lineWidth: 0.5)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.xs)
    }

    private var countLabel: some View {
        Text("\(count) selected")
            .font(.paseo(.callout, weight: .medium))
            .foregroundStyle(Palette.ink)
            .lineLimit(1)
    }

    @ViewBuilder
    private var actions: some View {
        Button("Archive", action: onArchive)
            .buttonStyle(.paseoDestructive(isWorking: isArchiving))
            .fixedSize(horizontal: true, vertical: false)
            .disabled(isArchiving || count == 0)

        Button(action: onExit) {
            Image(systemName: "xmark")
                .font(.glyph(.small, weight: .semibold))
                .foregroundStyle(Palette.secondaryInk)
                .frame(width: 36, height: 36)
                .background(Palette.chip, in: .circle)
                // A 36 pt visual sits inside the 44 pt hit frame, like the repo's other chips.
                .frame(width: Metrics.hitSize, height: Metrics.hitSize)
                .contentShape(.rect)
        }
        .buttonStyle(.paseoPress)
        .disabled(isArchiving)
        .accessibilityLabel("Exit selection")
    }
}

/// Reads only the selection objects, so a checkmark never re-runs the sidebar's header, footer
/// or sheets (R-1); nil height while select mode is off. It arrives and leaves along the bottom
/// edge with a settle, so the list is not shoved by a bare insertion.
struct SidebarSelectionBarHost: View {
    let sidebar: PaseoSidebar

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if sidebar.selection.isActive {
                SidebarSelectionBar(
                    count: sidebar.selection.count,
                    isArchiving: sidebar.selection.isArchiving,
                    onArchive: { sidebar.archiveSelectedWorkspaces() },
                    onExit: { sidebar.selection.exit() })
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(
            Motion.settle.resolved(reduceMotion: reduceMotion),
            value: sidebar.selection.isActive)
    }
}

extension PaseoSidebar {
    /// The selection bar's Archive button: snapshot the checked, not-already-archiving workspaces
    /// and hand them to the bulk flow. A selection whose rows all went away just closes.
    func archiveSelectedWorkspaces() {
        let selected = session.workspaceDirectory.workspaces.filter {
            selection.isSelected($0.id) && $0.archivingAt == nil
        }
        guard !selected.isEmpty else {
            selection.exit()
            return
        }
        archive.requestBulk(
            selected, session: session, toast: toast, selection: selection)
    }
}
#endif
