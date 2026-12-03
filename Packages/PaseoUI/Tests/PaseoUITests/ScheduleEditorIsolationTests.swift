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
            seed: ClaudeSchedulesView.EditorSeed(
                hostID: "h1", stored: stored, isHeartbeat: false),
            defaultCwd: "/repo", defaultProviderId: "mock")
    }

    private func makeStored(cadence: ScheduleCadence) -> StoredSchedule {
        let config = ScheduleNewAgentConfig(provider: "mock", cwd: "/repo")
        let summary = ScheduleSummary(
            id: "s1", prompt: "Run it", cadence: cadence, target: .newAgent(config),
            status: .active, createdAt: "2026-01-01T00:00:00Z",
            updatedAt: "2026-01-01T00:00:00Z")
        return StoredSchedule(summary: summary)
    }

    @Test func storedIntervalScheduleCanSave() {
        // `.every` has no editable cron, so the empty cron field must not block Save; otherwise a
        // stored interval schedule could never be renamed.
        let stored = makeStored(cadence: .every(everyMs: 3_600_000))
        var fields = makeFields(for: stored)
        fields.name = "Renamed"
        #expect(fields.cron.isEmpty)
        #expect(fields.canSave(isHeartbeat: false, hasReadOnlyCadence: true))
    }

    @Test func cronScheduleStillNeedsAValidExpression() {
        var fields = makeFields(for: makeStored(cadence: .cron(expression: "0 9 * * *", timezone: nil)))
        #expect(!fields.cronIsInvalid)
        fields.cron = "nonsense"
        #expect(!fields.canSave(isHeartbeat: false, hasReadOnlyCadence: false))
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

    // MARK: Policy

    private func project(root: String, kind: WorkspaceProjectKind) -> WorkspaceProjectDescriptor {
        WorkspaceProjectDescriptor(
            projectId: "p-\(root)", projectDisplayName: "Repo", projectRootPath: root,
            projectKind: kind)
    }

    @Test func targetKindUsesTheProjectListWhenNoWorkspaceIsOpen() {
        // A schedule whose project's workspaces were all archived still appears in `projects`,
        // and upstream resolves it through its project targets.
        let kind = ScheduleIsolationPolicy.targetKind(
            cwd: "/repo", workspaces: [],
            projects: [project(root: "/repo", kind: .git)])
        #expect(kind == .git)
    }

    @Test func targetKindIsNilWhenNoProjectMatches() {
        let kind = ScheduleIsolationPolicy.targetKind(
            cwd: "/elsewhere", workspaces: [],
            projects: [project(root: "/repo", kind: .git)])
        #expect(kind == nil)
    }

    @Test func worktreeNeedsGitAndASupportingHost() {
        let gitProjects = [project(root: "/repo", kind: .git)]
        #expect(
            ScheduleIsolationPolicy.canUseWorktree(
                cwd: "/repo", workspaces: [], projects: gitProjects,
                supportsWorkspaceOptions: true))
        #expect(
            !ScheduleIsolationPolicy.canUseWorktree(
                cwd: "/repo", workspaces: [], projects: gitProjects,
                supportsWorkspaceOptions: false))
        #expect(
            !ScheduleIsolationPolicy.canUseWorktree(
                cwd: "/repo", workspaces: [],
                projects: [project(root: "/repo", kind: .nonGit)],
                supportsWorkspaceOptions: true))
    }

    @Test func storedWorktreeIsPreservedUntilTheDirectoryLoads() {
        #expect(
            ScheduleIsolationPolicy.effective(
                stored: .worktree, canUseWorktree: false, hasLoaded: false) == .worktree)
    }

    @Test func storedWorktreeDowngradesOnceTheDirectoryProvesItUnavailable() {
        #expect(
            ScheduleIsolationPolicy.effective(
                stored: .worktree, canUseWorktree: false, hasLoaded: true) == .local)
        #expect(
            ScheduleIsolationPolicy.effective(
                stored: .worktree, canUseWorktree: true, hasLoaded: true) == .worktree)
        #expect(
            ScheduleIsolationPolicy.effective(
                stored: .local, canUseWorktree: true, hasLoaded: true) == .local)
    }
}
#endif
