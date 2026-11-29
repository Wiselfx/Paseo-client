#if canImport(UIKit)
import Observation

/// The sidebar's workspace multi-select (SA15), the iOS shape of upstream's zustand
/// `sidebar-selection` store: whether select mode is up, which workspaces are checked, and
/// whether a bulk archive owns the rows.
///
/// Touch has no Shift or Command, so a row press always toggles here (upstream's store does the
/// same for touch); range selection needs a keyboard modifier and is not reachable on iOS.
@MainActor
@Observable
final class WorkspaceSelection {
    private(set) var isActive = false
    private(set) var selectedIds: Set<String> = []
    /// True from the Archive button until the batch settles: both bar buttons stay disabled.
    private(set) var isArchiving = false

    var count: Int { isActive ? selectedIds.count : 0 }

    func isSelected(_ workspaceId: String) -> Bool {
        isActive && selectedIds.contains(workspaceId)
    }

    /// The row menu's "Select": starts select mode with that workspace checked.
    func enter(_ workspaceId: String) {
        isActive = true
        selectedIds = [workspaceId]
        isArchiving = false
    }

    /// A row tap while selecting toggles it. Toggling the last one off keeps select mode up with
    /// nothing selected, as upstream does (the bar then disables Archive).
    func toggle(_ workspaceId: String) {
        guard !isArchiving else { return }
        guard isActive else {
            enter(workspaceId)
            return
        }
        if selectedIds.contains(workspaceId) {
            selectedIds.remove(workspaceId)
        } else {
            selectedIds.insert(workspaceId)
        }
    }

    func setArchiving(_ archiving: Bool) { isArchiving = archiving }

    /// Drops workspaces that left the directory behind the selection's back (archived by another
    /// client, hidden by a filter): upstream reconciles the same way on every list change.
    func reconcile(available: Set<String>) {
        guard isActive else { return }
        let next = selectedIds.intersection(available)
        if next != selectedIds { selectedIds = next }
    }

    func exit() {
        isActive = false
        selectedIds.removeAll()
        isArchiving = false
    }
}
#endif
