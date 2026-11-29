import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// ST33: orchestration skills are host state behind the `agent.skills.*` RPCs, gated on
/// `features.skillManagement`. Upstream `use-agent-skills.ts`.
@Suite @MainActor
struct AgentSkillsStoreTests {
    private func serverInfo(skillManagement: Bool) throws -> ServerInfo {
        try JSONDecoder().decode(
            ServerInfo.self,
            from: Data(
                #"{"serverId":"host","features":{"skillManagement":\#(skillManagement)}}"#.utf8))
    }

    private func statusResponse(_ json: String) throws -> AgentSkillsStatusResponse {
        try JSONDecoder().decode(AgentSkillsStatusResponse.self, from: Data(json.utf8))
    }

    private func saveResult(_ json: String) throws -> AgentSkillsSaveResult {
        try JSONDecoder().decode(AgentSkillsSaveResult.self, from: Data(json.utf8))
    }

    private let driftStatus = """
        {"requestId":"1","state":"drift","ops":[
          {"kind":"add","name":"paseo-help"},
          {"kind":"update","name":"paseo"},
          {"kind":"delete","name":"retired-skill"}
        ],"available":["paseo","paseo-help"],"installed":["paseo","retired-skill"],
        "selection":{"mode":"all"}}
        """

    /// An old host never answers these requests, so the store must not send one.
    @Test func anOldHostIsNeverAsked() async throws {
        let client = FakeDaemonClient()
        let store = AgentSkillsStore(client: client)
        store.serverInfoChanged(try serverInfo(skillManagement: false))

        await store.load()

        #expect(!store.supportsSkillManagement)
        #expect(client.requests(AgentSkillsGetStatusRequest.self).isEmpty)
        #expect(store.phase == .idle)
    }

    /// Load adopts the status, and the Update affordance excludes deletions: those are the
    /// picker's decision, not something to offer as an update (upstream `maintenanceOps`).
    @Test func loadReadsDriftAndOffersOnlyMaintenanceOps() async throws {
        let client = FakeDaemonClient()
        let store = AgentSkillsStore(client: client)
        store.serverInfoChanged(try serverInfo(skillManagement: true))
        let response = try statusResponse(driftStatus)
        client.on(AgentSkillsGetStatusRequest.self) { _ in response }

        await store.load()

        #expect(store.status?.state == .drift)
        #expect(store.isInstalled)
        #expect(store.needsUpdate)
        #expect(store.maintenanceOps.map(\.name) == ["paseo-help", "paseo"])
        #expect(store.updateMessage == "Add skill paseo-help\nUpdate skill paseo")
        #expect(store.hasSelectedSkills)
        #expect(store.available == ["paseo", "paseo-help"])
    }

    /// A save that would delete unconfirmed directories returns `confirmationRequired` and leaves
    /// the previous selection in place; retrying with the names applies it.
    @Test func saveAsksForRemovalConfirmation() async throws {
        let client = FakeDaemonClient()
        let store = AgentSkillsStore(client: client)
        store.serverInfoChanged(try serverInfo(skillManagement: true))
        let asking = try saveResult("""
            {"requestId":"1","state":"up-to-date","ops":[],"available":["paseo","paseo-help"],
             "installed":["paseo","paseo-help"],"selection":{"mode":"all"},
             "confirmationRequired":{"removals":["paseo-help"]}}
            """)
        let saved = try saveResult("""
            {"requestId":"2","state":"up-to-date","ops":[],"available":["paseo","paseo-help"],
             "installed":["paseo"],"selection":{"mode":"custom","skills":["paseo"]},
             "confirmationRequired":null}
            """)
        client.on(AgentSkillsSaveSelectionRequest.self) { request in
            request.confirmedRemovals == nil ? asking : saved
        }

        let first = try await store.saveSelection(.custom(["paseo"]))
        #expect(first.confirmationRequired?.removals == ["paseo-help"])
        #expect(store.status?.selection == .all)

        let second = try await store.saveSelection(
            .custom(["paseo"]), confirmedRemovals: ["paseo-help"])
        #expect(second.confirmationRequired == nil)
        #expect(store.status?.selection == .custom(["paseo"]))
        #expect(store.status?.installed == ["paseo"])
    }

    /// Uninstall ends with nothing installed, and the switch-off state turns the row off.
    @Test func uninstallEndsNotInstalled() async throws {
        let client = FakeDaemonClient()
        let store = AgentSkillsStore(client: client)
        store.serverInfoChanged(try serverInfo(skillManagement: true))
        let response = try statusResponse("""
            {"requestId":"1","state":"not-installed","ops":[{"kind":"delete","name":"paseo"}],
             "available":["paseo"],"installed":[],"selection":{"mode":"all"}}
            """)
        client.on(AgentSkillsUninstallRequest.self) { _ in response }

        let uninstalled = await store.uninstall()

        #expect(uninstalled)
        #expect(!store.isInstalled)
        #expect(!store.needsUpdate)
        // With nothing installed and "all" selected, the switch is allowed: the bundle is
        // non-empty, so turning it back on installs everything.
        #expect(store.hasSelectedSkills)
    }
}
