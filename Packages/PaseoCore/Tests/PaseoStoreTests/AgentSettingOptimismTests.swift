import Foundation
import PaseoFixtures
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// The running agent's model/mode/thinking picks are optimistic: the snapshot shows the pick
/// before the daemon answers and rolls back on rejection, so the pickers can dismiss on the tap
/// (P03 sheet chrome). The setters return whether the daemon accepted the change.
@MainActor
struct AgentSettingOptimismTests {
    private func snapshot() throws -> AgentSnapshot {
        let json = """
        {
          "id": "agent-1", "provider": "opencode", "cwd": "/tmp/fixture-sandbox",
          "model": "old-model", "thinkingOptionId": "medium",
          "effectiveThinkingOptionId": "medium",
          "createdAt": "2026-11-08T21:02:50.312Z", "updatedAt": "2026-11-09T07:18:02.729Z",
          "lastUserMessageAt": null, "status": "idle", "activeTurn": null,
          "currentModeId": "build", "availableModes": [], "pendingPermissions": [], "labels": {}
        }
        """
        return try JSONDecoder().decode(AgentSnapshot.self, from: Data(json.utf8))
    }

    private func makeStore() throws -> (ConversationStore, FakeDaemonClient) {
        let client = FakeDaemonClient()
        let store = ConversationStore(agentId: "agent-1", client: client)
        store.applyAgent(try snapshot())
        return (store, client)
    }

    private nonisolated static func actionResponse(
        accepted: Bool = true, error: String? = nil
    ) throws -> AgentActionResponse {
        var errorJSON = "null"
        if let error {
            let escaped = error
                .replacingOccurrences(of: "\\", with: "\\\\")
                .replacingOccurrences(of: "\"", with: "\\\"")
            errorJSON = "\"\(escaped)\""
        }
        let json = """
        {"requestId":"r","agentId":"agent-1","accepted":\(accepted),"error":\(errorJSON),"notice":null}
        """
        return try JSONDecoder().decode(AgentActionResponse.self, from: Data(json.utf8))
    }

    @Test func modelPickIsVisibleBeforeTheDaemonAnswers() async throws {
        let (store, client) = try makeStore()
        let gate = Gate()
        client.on(SetAgentModelRequest.self) { _ in
            await gate.wait()
            return try Self.actionResponse()
        }

        let sending = Task { await store.setModel("new-model") }

        // The optimistic value lands synchronously, before the RPC suspends at the gate.
        try? await Task.sleep(for: .milliseconds(50))
        #expect(store.agent?.model == "new-model")

        await gate.open()
        let accepted = await sending.value
        #expect(accepted == true)
        #expect(store.agent?.model == "new-model")
        #expect(store.actionError == nil)
    }

    @Test func rejectedModelPickRollsBackAndReturnsFalse() async throws {
        let (store, client) = try makeStore()
        client.on(SetAgentModelRequest.self) { _ in
            try Self.actionResponse(accepted: false, error: "model not available")
        }

        let accepted = await store.setModel("nope")

        #expect(accepted == false)
        #expect(store.agent?.model == "old-model")
        #expect(store.actionError == "model not available")
    }

    @Test func thrownModelPickRollsBackAndReturnsFalse() async throws {
        struct Boom: Error {}
        let (store, client) = try makeStore()
        client.on(SetAgentModelRequest.self) { _ in throw Boom() }

        let accepted = await store.setModel("nope")

        #expect(accepted == false)
        #expect(store.agent?.model == "old-model")
        #expect(store.actionError != nil)
    }

    @Test func thinkingAndModePicksAreOptimistic() async throws {
        let (store, client) = try makeStore()
        let thinkingGate = Gate()
        let modeGate = Gate()
        client.on(SetAgentThinkingRequest.self) { _ in
            await thinkingGate.wait()
            return try Self.actionResponse()
        }
        client.on(SetAgentModeRequest.self) { _ in
            await modeGate.wait()
            return try Self.actionResponse()
        }

        let thinking = Task { await store.setThinking("high") }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(store.agent?.thinkingOptionId == "high")
        #expect(store.agent?.effectiveThinkingOptionId == "high")
        await thinkingGate.open()
        let thinkingAccepted = await thinking.value
        #expect(thinkingAccepted == true)

        let mode = Task { await store.setMode("plan") }
        try? await Task.sleep(for: .milliseconds(50))
        #expect(store.agent?.currentModeId == "plan")
        await modeGate.open()
        let modeAccepted = await mode.value
        #expect(modeAccepted == true)
    }
}
