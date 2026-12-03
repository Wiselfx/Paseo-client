import Foundation
import PaseoProtocol
import PaseoStore
import Testing

@testable import PaseoUI

/// 7454db9b0d: the row is pending from the press until the host answers, and a second press
/// while the check runs starts no second read.
@Suite @MainActor
struct WorkspaceArchivePendingTests {
    private actor ReadCounter {
        private var value = 0
        func bump() { value += 1 }
        func reads() -> Int { value }
    }

    private func makeWorkspace(kind: String = "worktree") throws -> WorkspaceDescriptor {
        let json = """
            {"id":"wks_pending","projectId":"prj_1","projectDisplayName":"P",
             "projectRootPath":"/tmp/p","projectKind":"git","workspaceKind":"\(kind)",
             "name":"pending","status":"done"}
            """
        return try JSONDecoder().decode(WorkspaceDescriptor.self, from: Data(json.utf8))
    }

    private func session() throws -> HostSession {
        let json = """
            {"requestId":"r","agentId":"a","direction":"tail","epoch":"e","reset":false,
             "staleCursor":false,"gap":false,"window":{"minSeq":0,"maxSeq":0,"nextSeq":1},
             "hasOlder":false,"hasNewer":false,"entries":[]}
            """
        let page = try JSONDecoder().decode(
            FetchAgentTimelineRequest.Response.self, from: Data(json.utf8))
        return HostSession(client: SyntheticDaemonClient(page: page))
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    @Test func twoRapidRequestsStartOneCheck() async throws {
        let actions = WorkspaceArchiveActions()
        let workspace = try makeWorkspace()
        let counter = ReadCounter()
        actions.worktreeRiskCheck = { _, _ in
            await counter.bump()
            try? await Task.sleep(for: .milliseconds(30))
            return WorktreeArchiveRisk(kind: .worktree, status: .init(aheadOfOrigin: 1))
        }

        actions.request(workspace, session: try session(), toast: nil)
        #expect(actions.pendingConfirmationIds == [workspace.id])
        // The row ignores a second press while the check is still running.
        actions.request(workspace, session: try session(), toast: nil)

        await waitUntil { actions.pendingWarning != nil }
        let reads = await counter.reads()
        #expect(reads == 1)
        #expect(actions.pendingConfirmationIds.isEmpty)
        #expect(actions.pendingWarning?.workspace.id == workspace.id)
    }

    @Test func aCleanCheckClearsThePendingId() async throws {
        let actions = WorkspaceArchiveActions()
        let workspace = try makeWorkspace()
        actions.worktreeRiskCheck = { _, _ in nil }

        actions.request(workspace, session: try session(), toast: nil)

        await waitUntil { actions.pendingConfirmationIds.isEmpty }
        #expect(actions.pendingConfirmationIds.isEmpty)
        #expect(actions.pendingWarning == nil)
    }

    @Test func cancellingTheWarningClearsThePendingId() async throws {
        let actions = WorkspaceArchiveActions()
        let workspace = try makeWorkspace()
        actions.worktreeRiskCheck = { _, _ in
            WorktreeArchiveRisk(kind: .worktree, status: nil)
        }

        actions.request(workspace, session: try session(), toast: nil)
        await waitUntil { actions.pendingWarning != nil }
        #expect(actions.pendingWarning != nil)

        actions.cancelWarning()

        #expect(actions.pendingWarning == nil)
        #expect(actions.pendingConfirmationIds.isEmpty)
    }

    @Test func aNonWorktreeStartsNoCheck() async throws {
        let actions = WorkspaceArchiveActions()
        let workspace = try makeWorkspace(kind: "local_checkout")
        let counter = ReadCounter()
        actions.worktreeRiskCheck = { _, _ in
            await counter.bump()
            return nil
        }

        actions.request(workspace, session: try session(), toast: nil)
        try await Task.sleep(for: .milliseconds(50))

        let reads = await counter.reads()
        #expect(reads == 0)
        #expect(actions.pendingConfirmationIds.isEmpty)
    }
}
