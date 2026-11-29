import Foundation
import PaseoFixtures
import PaseoProtocol
import Testing

/// Wire coverage for `checkout.worktrees.list` (GT17; `Upstream: packages/protocol/src/messages.ts`
/// `CheckoutWorktreeSchema`, `CheckoutWorktreesListRequestSchema`, `CheckoutWorktreesListResponseSchema`).
@Suite struct WorktreesWireTests {
    private func payload<P: Decodable & Sendable>(_ name: String, as type: P.Type) throws -> P {
        try JSONDecoder().decode(
            SessionPayloadEnvelope<P>.self, from: Fixture.data(name, in: "git-extras")
        ).payload
    }

    @Test func encodesTheNamespacedListRequest() throws {
        let data = try JSONEncoder().encode(
            SessionRequestEnvelope(CheckoutWorktreesListRequest(cwd: "/tmp/fixture-git/repo")))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let message = try #require(root["message"] as? [String: Any])
        #expect(message["type"] as? String == "checkout.worktrees.list.request")
        #expect(message["cwd"] as? String == "/tmp/fixture-git/repo")
        #expect(message["requestId"] as? String != nil)
    }

    @Test func decodesTheCapturedResponse() throws {
        let response = try payload(
            "checkout_worktrees_list_response", as: CheckoutWorktreesListRequest.Response.self)
        #expect(response.cwd == "/tmp/fixture-git/scratch-repo")
        #expect(response.error == nil)
        #expect(response.requestId == "wt-1")
        #expect(response.worktrees.count == 2)

        let projectDirectory = try #require(response.worktrees.first)
        #expect(projectDirectory.path == "/tmp/fixture-git/scratch-repo")
        #expect(projectDirectory.branchName == "main")
        #expect(projectDirectory.head == "0123abcd")
        #expect(projectDirectory.containsCwd)
        #expect(projectDirectory.id == projectDirectory.path)
        // `toISOString()` always carries milliseconds.
        #expect(projectDirectory.createdAtDate != nil)

        let detached = try #require(response.worktrees.last)
        #expect(detached.branchName == nil)
        #expect(detached.containsCwd == false)
        #expect(detached.createdAtDate != nil)
    }

    @Test func parsesATimestampWithoutMillisecondsToo() {
        let worktree = CheckoutWorktree(
            path: "/tmp/repo", createdAt: "2026-11-01T10:00:00Z")
        #expect(worktree.createdAtDate != nil)
    }
}
