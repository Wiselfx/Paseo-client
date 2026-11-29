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
        HStack(spacing: Space.sm) {
            Text("\(count) selected")
                .font(.paseo(.callout, weight: .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: Space.sm)

            Button("Archive", action: onArchive)
                .buttonStyle(.paseoPrimary(isWorking: isArchiving))
                .fixedSize(horizontal: true, vertical: false)
                .disabled(isArchiving || count == 0)

            Button(action: onExit) {
                Image(systemName: "xmark")
                    .font(.glyph(.small, weight: .semibold))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: 36, height: 36)
                    .background(Palette.chip, in: .circle)
            }
            .buttonStyle(.plain)
            .disabled(isArchiving)
            .accessibilityLabel("Exit selection")
        }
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
}

/// Reads only the selection objects, so a checkmark never re-runs the sidebar's header, footer
/// or sheets (R-1); nil height while select mode is off.
struct SidebarSelectionBarHost: View {
    let sidebar: PaseoSidebar

    var body: some View {
        if sidebar.selection.isActive {
            SidebarSelectionBar(
                count: sidebar.selection.count,
                isArchiving: sidebar.selection.isArchiving,
                onArchive: { sidebar.archiveSelectedWorkspaces() },
                onExit: { sidebar.selection.exit() })
        }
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
