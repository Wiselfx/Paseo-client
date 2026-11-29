import Testing

@testable import PaseoUI

/// SA15: the touch shape of upstream's `sidebar-selection` state. Upstream's range-selection
/// tests need Shift/Command, which a row press cannot carry on iOS, so this covers the parts a
/// tap exposes: entering, toggling, reconciling and exiting.
@Suite @MainActor
struct WorkspaceSelectionTests {
    @Test func enteringSelectsTheClickedWorkspace() {
        let selection = WorkspaceSelection()
        selection.enter("w1")
        #expect(selection.isActive)
        #expect(selection.isSelected("w1"))
        #expect(selection.count == 1)
    }

    @Test func aRowTapTogglesAndTheLastCheckMayLeaveZeroSelected() {
        let selection = WorkspaceSelection()
        selection.enter("w1")
        selection.toggle("w2")
        #expect(selection.selectedIds == ["w1", "w2"])

        selection.toggle("w1")
        #expect(!selection.isSelected("w1"))
        #expect(selection.isActive)

        selection.toggle("w2")
        #expect(selection.count == 0)
        #expect(selection.isActive)
    }

    @Test func reconcileDropsWorkspacesThatLeftTheDirectory() {
        let selection = WorkspaceSelection()
        selection.enter("w1")
        selection.toggle("w2")
        selection.reconcile(available: ["w1"])
        #expect(selection.selectedIds == ["w1"])
        #expect(selection.isActive)
    }

    @Test func exitClearsEverything() {
        let selection = WorkspaceSelection()
        selection.enter("w1")
        selection.setArchiving(true)
        selection.exit()
        #expect(!selection.isActive)
        #expect(selection.count == 0)
        #expect(!selection.isArchiving)
    }
}
