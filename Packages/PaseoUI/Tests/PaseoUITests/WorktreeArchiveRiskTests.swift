import PaseoProtocol
import Testing

@testable import PaseoUI

/// c9ec9863ba: only a confirmed dirty worktree forces removal; every other warning must not.
@Suite struct WorktreeArchiveRiskTests {
    @Test func dirtyAndUnpushedForcesAndShowsBoth() throws {
        let risk = try #require(
            WorktreeArchiveRisk(
                kind: .worktree,
                status: .init(
                    isDirty: true, aheadOfOrigin: 2, uncommittedFiles: 3)))
        #expect(risk.isDirty)
        #expect(risk.message == "3 uncommitted files · 2 unpushed commits")
    }

    @Test func dirtyWithoutAFileCountStillForces() throws {
        let risk = try #require(
            WorktreeArchiveRisk(kind: .worktree, status: .init(isDirty: true)))
        #expect(risk.isDirty)
        #expect(risk.message == "Uncommitted changes")
    }

    @Test func unpushedOnlyDoesNotForce() throws {
        let risk = try #require(
            WorktreeArchiveRisk(
                kind: .worktree, status: .init(aheadOfOrigin: 1)))
        #expect(!risk.isDirty)
        #expect(risk.message == "1 unpushed commit")
    }

    @Test func unreadableStatusWarnsButDoesNotForce() throws {
        let risk = try #require(WorktreeArchiveRisk(kind: .worktree, status: nil))
        #expect(!risk.isDirty)
        #expect(risk.message == "This worktree's status could not be read.")
    }

    @Test func cleanWorktreeNeedsNoConfirmation() {
        #expect(WorktreeArchiveRisk(kind: .worktree, status: .init()) == nil)
        #expect(
            WorktreeArchiveRisk(
                kind: .worktree, status: .init(isDirty: false, aheadOfOrigin: 0)) == nil)
    }

    @Test func nonWorktreesNeverConfirmOrForce() {
        #expect(WorktreeArchiveRisk(kind: .localCheckout, status: nil) == nil)
        #expect(
            WorktreeArchiveRisk(kind: .checkout, status: .init(isDirty: true, uncommittedFiles: 2))
                == nil)
        #expect(WorktreeArchiveRisk(kind: .directory, status: nil) == nil)
    }
}
