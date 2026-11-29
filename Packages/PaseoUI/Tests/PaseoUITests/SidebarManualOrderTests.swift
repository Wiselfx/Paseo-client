import Testing
@testable import PaseoUI

/// The manual drag-order helpers, mirroring upstream `sidebar-reorder.test.ts` and the
/// "applies manual order only when requested without mutating the automatic baseline" case in
/// `selectors.test.ts`.
struct SidebarManualOrderTests {
    @Test func unseenWorkspacesJoinTheHead() {
        // Upstream: baseline [new, b, a] + stored [filtered, a, b] → [new, a, b].
        #expect(
            PaseoSidebar.manualOrderIds(
                baseline: ["new", "b", "a"], stored: ["filtered", "a", "b"])
                == ["new", "a", "b"])
    }

    @Test func withoutAStoredOrderTheBaselineStands() {
        #expect(PaseoSidebar.manualOrderIds(baseline: ["b", "a"], stored: []) == ["b", "a"])
    }

    @Test func movedVisibleIdsInsertsBeforeAndAfterTheTarget() {
        #expect(
            PaseoSidebar.movedVisibleIds(
                visibleIds: ["a", "b", "c"], draggedId: "a", targetId: "b", insertAfter: true)
                == ["b", "a", "c"])
        #expect(
            PaseoSidebar.movedVisibleIds(
                visibleIds: ["a", "b", "c"], draggedId: "c", targetId: "b", insertAfter: false)
                == ["a", "c", "b"])
    }

    @Test func droppingOnItselfIsNotAMove() {
        #expect(
            PaseoSidebar.movedVisibleIds(
                visibleIds: ["a", "b"], draggedId: "a", targetId: "a", insertAfter: true)
                == nil)
    }

    @Test func mergedOrderAppendsHiddenKeysAfterVisibleOnes() {
        // Upstream `mergeWithRemainder`: [a, x, b, y] + reordered [b, a] → [b, a, x, y].
        #expect(
            PaseoSidebar.mergedManualOrder(
                stored: ["a", "x", "b", "y"], visibleIds: ["a", "b"],
                reorderedVisibleIds: ["b", "a"])
                == ["b", "a", "x", "y"])
    }

    @Test func unchangedVisibleOrderWritesNothing() {
        #expect(
            PaseoSidebar.mergedManualOrder(
                stored: ["stale", "hidden"], visibleIds: [], reorderedVisibleIds: [])
                == nil)
        #expect(
            PaseoSidebar.mergedManualOrder(
                stored: ["x", "a", "b"], visibleIds: ["a", "b"],
                reorderedVisibleIds: ["a", "b"])
                == nil)
    }
}
