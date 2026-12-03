#if canImport(UIKit)
import SwiftUI

/// A workspace row plus a drag handle, shown only while the manual sort is active. The handle
/// is its own hit target beside the row's button, so a tap still opens the workspace; dropping
/// another row on either half inserts before or after this one.
struct SidebarReorderableWorkspaceRow: View {
    let model: SidebarRowModel
    let actions: SidebarRowActions
    /// The visible order, which is the drag payload's allowlist: a drop carrying a workspace
    /// outside this project's rows is ignored.
    let visibleIds: [String]
    let onMove: (_ draggedId: String, _ targetId: String, _ insertAfter: Bool) -> Void

    @State private var rowHeight: CGFloat = 0
    @State private var isDropTarget = false

    var body: some View {
        HStack(spacing: 0) {
            SidebarWorkspaceRow(model: model, actions: actions)
                .equatable()
            dragHandle
        }
        .background(
            isDropTarget ? Palette.chip : Color.clear,
            in: .rect(cornerRadius: Radius.sm)
        )
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            rowHeight = height
        }
        .dropDestination(for: SidebarWorkspaceDragPayload.self) { items, location in
            guard let draggedId = items.first?.workspaceId,
                draggedId != model.workspace.id,
                visibleIds.contains(draggedId)
            else { return false }
            onMove(draggedId, model.workspace.id, location.y > rowHeight / 2)
            return true
        } isTargeted: { targeted in
            isDropTarget = targeted
        }
    }

    private var dragHandle: some View {
        Image(systemName: "line.3.horizontal")
            .font(.glyph(.small, weight: .medium))
            .foregroundStyle(Palette.tertiaryInk)
            .frame(width: 44, height: 44)
            .contentShape(.rect)
            .draggable(SidebarWorkspaceDragPayload(workspaceId: model.workspace.id)) {
                // The lifted thing is the row's name, not the grey handle glyph.
                Text(model.title)
                    .font(.paseo(.callout, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, Space.md)
                    .padding(.vertical, Space.sm)
                    .background(Palette.panel, in: .rect(cornerRadius: Radius.md))
            }
            .accessibilityLabel("Reorder \(model.title)")
            .accessibilityHint("Drag to change the workspace order")
            // VoiceOver cannot drag; these call the same move the drop does, so touch and
            // assistive input cannot disagree about the resulting order.
            .accessibilityAction(named: "Move up") { move(by: -1) }
            .accessibilityAction(named: "Move down") { move(by: 1) }
    }

    private func move(by offset: Int) {
        guard let index = visibleIds.firstIndex(of: model.workspace.id),
            visibleIds.indices.contains(index + offset)
        else { return }
        onMove(model.workspace.id, visibleIds[index + offset], offset > 0)
    }
}
#endif
