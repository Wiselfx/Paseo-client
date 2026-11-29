import Foundation
import PaseoProtocol
import Testing
@testable import PaseoUI

/// The archive rules and dialog copy, from upstream `subagents/archive-finished.ts`,
/// `subagents/archive-subagent.ts` and their tests. Snapshots are decoded from the wire shape,
/// as the app receives them.
private func agent(
    title: String? = "Child",
    status: String = "idle",
    backgroundWork: [String: Int]? = nil,
    archivedAt: String? = nil
) -> AgentSnapshot {
    var json: [String: Any] = [
        "id": "child",
        "provider": "codex",
        "cwd": "/repo",
        "status": status,
        "createdAt": "2026-01-01T00:00:00Z",
        "updatedAt": "2026-01-01T00:00:00Z",
        "availableModes": [],
        "pendingPermissions": [],
    ]
    if let title { json["title"] = title }
    if let backgroundWork { json["backgroundWork"] = backgroundWork }
    if let archivedAt { json["archivedAt"] = archivedAt }
    return try! JSONDecoder().decode(
        AgentSnapshot.self, from: JSONSerialization.data(withJSONObject: json))
}

private func provider(_ status: String) -> ProviderSubagent {
    let json: [String: Any] = [
        "id": "sub",
        "parentAgentId": "parent",
        "provider": "claude",
        "status": status,
        "createdAt": "2026-01-01T00:00:00Z",
        "updatedAt": "2026-01-01T00:00:00Z",
    ]
    return try! JSONDecoder().decode(
        ProviderSubagent.self, from: JSONSerialization.data(withJSONObject: json))
}

struct SubagentArchiveTests {
    @Test func finishedProviderRowsStopAtTheProvidersOwnStatuses() {
        #expect(SubagentArchive.isFinished(provider: provider("completed")))
        #expect(SubagentArchive.isFinished(provider: provider("failed")))
        #expect(SubagentArchive.isFinished(provider: provider("canceled")))
        #expect(!SubagentArchive.isFinished(provider: provider("running")))
        // Upstream's list is exhaustive: an unknown status is not "finished".
        #expect(!SubagentArchive.isFinished(provider: provider("paused")))
    }

    @Test func eligibilityOnlyTakesIdleOrErroredChildrenWithoutBackgroundWork() {
        #expect(SubagentArchive.canArchive(agent(status: "idle")))
        #expect(SubagentArchive.canArchive(agent(status: "error")))
        #expect(!SubagentArchive.canArchive(agent(status: "running")))
        #expect(!SubagentArchive.canArchive(agent(status: "initializing")))
        #expect(!SubagentArchive.canArchive(agent(archivedAt: "2026-01-01T00:00:00Z")))
        #expect(
            !SubagentArchive.canArchive(agent(backgroundWork: ["count": 1, "runningCount": 0])))
    }

    @Test func runningDialogCopyNamesTheChildAndWarns() {
        let child = agent(title: "Review branch", status: "running")
        #expect(SubagentArchive.dialogTitle(child) == "Archive running subagent?")
        #expect(
            SubagentArchive.dialogMessage(child)
                == "Review branch is still running. Archiving it will stop the subagent and remove it from the track."
        )
    }

    @Test func initializingIsNotRunningCopy() {
        let child = agent(title: "Starting child", status: "initializing")
        #expect(SubagentArchive.dialogTitle(child) == "Archive subagent?")
        #expect(
            SubagentArchive.dialogMessage(child)
                == "Remove Starting child from the track. The subagent will be archived.")
    }

    @Test func idleDialogCopyIsAPlainRemoval() {
        let child = agent(title: "Review branch", status: "idle")
        #expect(SubagentArchive.dialogTitle(child) == "Archive subagent?")
        #expect(
            SubagentArchive.dialogMessage(child)
                == "Remove Review branch from the track. The subagent will be archived.")
    }

    @Test func placeholderTitlesFallBackToThisSubagent() {
        for title in ["New Agent", "  "] {
            let child = agent(title: title, status: "idle")
            #expect(SubagentArchive.dialogTitle(child) == "Archive subagent?")
            #expect(
                SubagentArchive.dialogMessage(child)
                    == "Remove this subagent from the track. The subagent will be archived.")
        }
    }

    @Test func passiveBackgroundWorkWarnsThatArchivingStopsIt() {
        let child = agent(
            title: "Check relay", status: "idle",
            backgroundWork: ["count": 1, "runningCount": 0])
        #expect(SubagentArchive.dialogTitle(child) == "Archive subagent?")
        #expect(
            SubagentArchive.dialogMessage(child)
                == "Archiving Check relay will stop its background work and remove it from the track."
        )
    }

    @Test func runningBackgroundWorkUsesRunningCopy() {
        let child = agent(
            title: "Check relay", status: "idle",
            backgroundWork: ["count": 1, "runningCount": 1])
        #expect(SubagentArchive.dialogTitle(child) == "Archive running subagent?")
    }

    @Test func failingSetIgnoresOrderAndDuplicates() {
        #expect(
            SubagentArchive.signature(providerIDs: ["b"], managedIDs: ["a"])
                == SubagentArchive.signature(providerIDs: ["a"], managedIDs: ["b"]))
    }
}
