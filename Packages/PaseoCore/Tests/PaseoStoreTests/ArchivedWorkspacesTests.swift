import Foundation
import PaseoProtocol
import Testing

@testable import PaseoStore

/// SA20: archived workspaces folded from agent history, mirroring upstream
/// `archived-workspaces/internal/group.test.ts`.
@Suite struct ArchivedWorkspacesTests {
    private let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    // MARK: Fixtures

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// An agent snapshot decoded from a minimal payload, the way the daemon sends it. The real
    /// initializer is internal to `PaseoProtocol`, and JSON is the shape these values arrive in.
    private func agent(
        id: String,
        workspaceId: String? = "ws-1",
        title: String? = nil,
        archivedMinutes: Int? = nil,
        activeMinutes: Int = 0,
        cwd: String = "/repos/payments"
    ) throws -> AgentSnapshot {
        var object: [String: Any] = [
            "id": id,
            "provider": "claude",
            "cwd": cwd,
            "status": "closed",
            "createdAt": iso(t0),
            "updatedAt": iso(t0.addingTimeInterval(TimeInterval(activeMinutes * 60))),
            "availableModes": [String](),
            "pendingPermissions": [String](),
        ]
        if let workspaceId { object["workspaceId"] = workspaceId }
        if let title { object["title"] = title }
        if let archivedMinutes {
            object["archivedAt"] = iso(t0.addingTimeInterval(TimeInterval(archivedMinutes * 60)))
        }
        return try JSONDecoder().decode(
            AgentSnapshot.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func placement(
        workspaceName: String? = "Billing cleanup",
        projectName: String = "payments",
        branch: String? = "billing-cleanup"
    ) throws -> ProjectPlacement {
        var object: [String: Any] = [
            "projectKey": "prj-payments",
            "projectName": projectName,
        ]
        if let workspaceName { object["workspaceName"] = workspaceName }
        if let branch {
            object["checkout"] = [
                "cwd": "/repos/payments", "isGit": true, "currentBranch": branch,
            ]
        }
        return try JSONDecoder().decode(
            ProjectPlacement.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func groups(
        _ entries: [AgentSnapshot], placements: [String: ProjectPlacement] = [:]
    ) -> [ArchivedWorkspace] {
        groupArchivedWorkspaces(
            entries: entries, placements: placements, activeWorkspaceIds: [])
    }

    // MARK: Grouping

    @Test func foldsAWorkspaceAgentsIntoOneEntryLedByItsMostRecentAgent() throws {
        let projectPlacement = try placement()
        let workspace = try #require(
            groups(
                [
                    try agent(
                        id: "older", title: "Audit invoices", archivedMinutes: 5,
                        activeMinutes: 1),
                    try agent(
                        id: "newer", title: "Fix totals", archivedMinutes: 4,
                        activeMinutes: 3),
                ],
                placements: ["older": projectPlacement, "newer": projectPlacement]
            ).first)

        #expect(workspace.workspaceId == "ws-1")
        #expect(workspace.name == "Billing cleanup")
        #expect(workspace.projectName == "payments")
        #expect(workspace.projectKey == "prj-payments")
        #expect(workspace.branch == "billing-cleanup")
        #expect(workspace.archivedAt == t0.addingTimeInterval(5 * 60))
        #expect(workspace.agents.map(\.id) == ["newer", "older"])
    }

    @Test func leavesOutWorkspacesStillActiveOnTheirHost() throws {
        let workspaces = groupArchivedWorkspaces(
            entries: [try agent(id: "a", archivedMinutes: 2, activeMinutes: 1)],
            placements: [:],
            activeWorkspaceIds: ["ws-1"])

        #expect(workspaces.isEmpty)
    }

    @Test func leavesOutAnInactiveWorkspaceWithNoArchivedAgent() throws {
        let workspaces = groups([try agent(id: "a", activeMinutes: 1)])

        #expect(workspaces.isEmpty)
    }

    @Test func listsTheLatestArchiveFirst() throws {
        let workspaces = groups([
            try agent(id: "a", workspaceId: "ws-a", archivedMinutes: 2, activeMinutes: 1),
            try agent(id: "b", workspaceId: "ws-b", archivedMinutes: 9, activeMinutes: 1),
        ])

        #expect(workspaces.map(\.workspaceId) == ["ws-b", "ws-a"])
    }

    @Test func skipsAgentsWithNoWorkspaceAndNamesAnUnnamedWorkspaceAfterItsFolder() throws {
        let workspaces = groups([
            try agent(id: "loose", workspaceId: nil, archivedMinutes: 2, activeMinutes: 1),
            try agent(
                id: "a", archivedMinutes: 2, activeMinutes: 1, cwd: "/repos/receipts"),
        ], placements: ["a": try placement(workspaceName: nil, branch: nil)])

        #expect(workspaces.count == 1)
        #expect(workspaces.first?.name == "receipts")
        #expect(workspaces.first?.branch == nil)
    }

    @Test func matchesNameProjectBranchOrAnAgentTitle() throws {
        let projectPlacement = try placement()
        let workspace = try #require(
            groups(
                [try agent(id: "a", title: "Fix totals", archivedMinutes: 2)],
                placements: ["a": projectPlacement]
            ).first)

        #expect(workspace.matches("billing"))
        #expect(workspace.matches("payments"))
        #expect(workspace.matches("billing-cleanup"))
        #expect(workspace.matches("totals"))
        // Every query word must hit some field, but words may spread across fields.
        #expect(workspace.matches("billing totals"))
        #expect(workspace.matches("cleanup fix totals"))
        #expect(!workspace.matches("billing receipts"))
        #expect(!workspace.matches("receipts"))
        #expect(!workspace.matches(""))
    }
}
