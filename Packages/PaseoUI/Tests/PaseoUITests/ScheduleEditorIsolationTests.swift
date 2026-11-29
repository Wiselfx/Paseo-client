#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import Testing
@testable import PaseoUI

/// The Isolation choice the schedule editor shows and sends. Upstream gates it on a git project
/// and a host with workspace multiplicity; the daemon receives the effective value only on such
/// a host.
struct ScheduleEditorIsolationTests {
    private func makeStored(isolation: ScheduleIsolation?) -> StoredSchedule {
        let config = ScheduleNewAgentConfig(provider: "mock", cwd: "/repo", isolation: isolation)
        let summary = ScheduleSummary(
            id: "s1", prompt: "Run it",
            cadence: .cron(expression: "0 9 * * *", timezone: nil),
            target: .newAgent(config), status: .active,
            createdAt: "2026-01-01T00:00:00Z", updatedAt: "2026-01-01T00:00:00Z")
        return StoredSchedule(summary: summary)
    }

    private func makeFields(for stored: StoredSchedule?) -> ScheduleEditorFields {
        ScheduleEditorFields(
            seed: ClaudeSchedulesView.EditorSeed(stored: stored, isHeartbeat: false),
            defaultCwd: "/repo", defaultProviderId: "mock")
    }

    @Test func newScheduleDefaultsToProjectDirectory() {
        #expect(makeFields(for: nil).isolation == .local)
    }

    @Test func createSendsTheEffectiveIsolationOnSupportingHosts() {
        let fields = makeFields(for: nil)
        let draft = fields.draft(supportsWorkspaceOptions: true, isolation: .worktree)
        guard case .newAgent(let config) = draft.target else {
            Issue.record("expected a new-agent target")
            return
        }
        #expect(config.isolation == .worktree)
    }

    @Test func createOmitsIsolationOnOlderHosts() {
        let fields = makeFields(for: nil)
        let draft = fields.draft(supportsWorkspaceOptions: false, isolation: .local)
        guard case .newAgent(let config) = draft.target else {
            Issue.record("expected a new-agent target")
            return
        }
        #expect(config.isolation == nil)
    }

    @Test func storedIsolationOpensInTheEditor() {
        #expect(makeFields(for: makeStored(isolation: .worktree)).isolation == .worktree)
    }

    @Test func editSendsIsolationEvenWhenNothingElseChanged() {
        let stored = makeStored(isolation: .worktree)
        var fields = makeFields(for: stored)
        fields.name = "Renamed"
        let edits = fields.edits(
            for: stored, hasReadOnlyCadence: false, supportsWorkspaceOptions: true,
            isolation: .worktree)
        #expect(edits.newAgentConfig?.isolation == .worktree)
    }

    @Test func editOmitsIsolationOnOlderHosts() {
        let stored = makeStored(isolation: .worktree)
        var fields = makeFields(for: stored)
        fields.name = "Renamed"
        let edits = fields.edits(
            for: stored, hasReadOnlyCadence: false, supportsWorkspaceOptions: false,
            isolation: .local)
        #expect(edits.newAgentConfig == nil)
    }
}
#endif
