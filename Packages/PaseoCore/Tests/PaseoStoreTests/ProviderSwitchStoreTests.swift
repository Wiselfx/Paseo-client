import Foundation
import PaseoProtocol
import Testing

@testable import PaseoStore

/// In-chat provider switching (upstream 5f453a2f74): staged drafts, the send that goes out as
/// `agent.provider.switch.request`, optimistic rows and rollback, queue gating and
/// `expectedProvider` on live settings. Everything is gated on `features.providerSwitching`.
@Suite @MainActor
struct ProviderSwitchStoreTests {
    private func serverInfo(
        providerSwitching: Bool, agentMessageQueue: Bool = false
    ) throws -> ServerInfo {
        let json = """
        {"serverId":"host-1","features":{
          "providerSwitching":\(providerSwitching),
          "agentMessageQueue":\(agentMessageQueue)
        }}
        """
        return try JSONDecoder().decode(ServerInfo.self, from: Data(json.utf8))
    }

    private func snapshot(
        provider: String = "claude", model: String? = "claude-opus-4",
        updatedAt: String = "2026-12-01T00:00:00.000Z"
    ) throws -> AgentSnapshot {
        let modelJSON = model.map { "\"\($0)\"" } ?? "null"
        let json = """
        {
          "id": "agent-1", "provider": "\(provider)", "cwd": "/tmp/paseo-fixture",
          "model": \(modelJSON),
          "createdAt": "2026-11-01T00:00:00.000Z", "updatedAt": "\(updatedAt)",
          "status": "idle", "activeTurn": null, "currentModeId": "build",
          "availableModes": [], "pendingPermissions": [], "labels": {},
          "features": [{"type":"toggle","id":"fast_mode","label":"Fast","value":false}]
        }
        """
        return try JSONDecoder().decode(AgentSnapshot.self, from: Data(json.utf8))
    }

    private func makeStore(
        _ snapshot: AgentSnapshot, _ info: ServerInfo
    ) -> (ConversationStore, FakeDaemonClient) {
        let client = FakeDaemonClient()
        let store = ConversationStore(agentId: snapshot.id, client: client)
        store.applyAgent(snapshot)
        store.update(serverInfo: info)
        return (store, client)
    }

    private nonisolated static func actionResponse() throws -> AgentActionResponse {
        try JSONDecoder().decode(
            AgentActionResponse.self,
            from: Data(#"{"requestId":"r","agentId":"agent-1","accepted":true,"error":null}"#.utf8))
    }

    private func turnStarted() throws -> AgentStreamPayload {
        let json = """
        {"agentId":"agent-1","timestamp":"2026-12-01T00:00:00.000Z",
         "event":{"type":"turn_started","turnId":"t1"}}
        """
        return try JSONDecoder().decode(AgentStreamPayload.self, from: Data(json.utf8))
    }

    // MARK: Staging

    @Test func stagingIsPerAgentAndOnlyEffectiveForAnotherProvider() throws {
        let store = ProviderSwitchStore()
        store.stage(StagedProviderSwitch(provider: "codex"), for: "a")
        #expect(store.staged(for: "a") == nil, "nothing is staged without the feature")

        store.update(serverInfo: try serverInfo(providerSwitching: true))
        store.stage(StagedProviderSwitch(provider: "codex", model: "gpt-5"), for: "a")
        store.stage(StagedProviderSwitch(provider: "pi"), for: "b")

        #expect(store.staged(for: "a")?.provider == "codex")
        #expect(store.staged(for: "b")?.provider == "pi")
        #expect(store.effective(for: "a", liveProvider: "codex") == nil,
                "a draft naming the live provider is not a switch")
        #expect(store.effective(for: "a", liveProvider: "claude")?.model == "gpt-5")
        #expect(store.effective(for: "b", liveProvider: "claude")?.provider == "pi")

        store.patch(for: "a") { $0.modeId = "plan" }
        #expect(store.staged(for: "a")?.modeId == "plan")

        // A newer draft survives settling an older one (upstream's sentDraft identity check).
        let sent = try #require(store.staged(for: "a"))
        store.stage(StagedProviderSwitch(provider: "omp"), for: "a")
        store.settle(sent, for: "a")
        #expect(store.staged(for: "a")?.provider == "omp")
        store.settle(try #require(store.staged(for: "a")), for: "a")
        #expect(store.staged(for: "a") == nil)

        store.clear(for: "b")
        #expect(store.staged(for: "b") == nil)
    }

    @Test func thePickerIsDisabledMidTurnWithoutTheQueueFeature() throws {
        let store = ProviderSwitchStore()
        store.update(serverInfo: try serverInfo(providerSwitching: true, agentMessageQueue: false))
        #expect(store.isPickerEnabled(isRunning: false))
        #expect(!store.isPickerEnabled(isRunning: true))

        store.update(serverInfo: try serverInfo(providerSwitching: true, agentMessageQueue: true))
        #expect(store.isPickerEnabled(isRunning: true))

        store.update(serverInfo: try serverInfo(providerSwitching: false))
        #expect(!store.isPickerEnabled(isRunning: false), "absent feature hides every control")
        #expect(store.expectedProvider(liveProvider: "claude") == nil)
    }

    // MARK: Sending

    @Test func sendUsesTheSwitchRequestAndAppliesTheAcceptedSnapshot() async throws {
        let (store, client) = makeStore(
            try snapshot(provider: "claude"),
            try serverInfo(providerSwitching: true))
        store.providerSwitch.stage(
            StagedProviderSwitch(
                provider: "codex", model: "gpt-5", modeId: "build",
                thinkingOptionId: "high"),
            for: "agent-1")

        let codex = try snapshot(
            provider: "codex", model: "gpt-5", updatedAt: "2026-12-01T01:00:00.000Z")
        client.on(AgentProviderSwitchRequest.self) { request in
            AgentProviderSwitchRequest.Response(
                requestId: request.requestId, agentId: request.agentId,
                accepted: true, agent: codex, error: nil)
        }

        let image = ImageAttachment(data: Data([1, 2, 3]), mimeType: "image/png")
        let attachment = AgentAttachment.text(.init(text: "carried over"))
        _ = await store.sendWithAttachments("continue here", images: [image], attachments: [attachment])

        let request = try #require(client.requests(AgentProviderSwitchRequest.self).last)
        #expect(request.provider == "codex")
        #expect(request.model == "gpt-5")
        #expect(request.modeId == "build")
        #expect(request.thinkingOptionId == "high")
        #expect(request.text == "continue here")
        #expect(!request.messageId.isEmpty)
        #expect(request.images?.count == 1)
        #expect(request.attachments.count == 1)
        #expect(client.requests(SendAgentMessageRequest.self).isEmpty,
                "a staged switch never falls back to send_agent_message")

        #expect(store.agent?.provider == "codex")
        #expect(store.providerSwitch.staged(for: "agent-1") == nil)
        #expect(store.actionError == nil)
        // The optimistic marker and bubble stay until the daemon's timeline confirms them.
        let markers = store.timeline.rows.filter {
            if case .providerSwitch = $0.item { return true } else { return false }
        }
        #expect(markers.count == 1)
        #expect(markers.first?.isPending == true)
    }

    @Test func aRejectedSwitchRollsBackButKeepsTheStagedDraft() async throws {
        let (store, client) = makeStore(
            try snapshot(provider: "claude"),
            try serverInfo(providerSwitching: true))
        let draft = StagedProviderSwitch(provider: "codex", model: "gpt-5")
        store.providerSwitch.stage(draft, for: "agent-1")

        client.on(AgentProviderSwitchRequest.self) { request in
            AgentProviderSwitchRequest.Response(
                requestId: request.requestId, agentId: request.agentId,
                accepted: false, agent: nil, error: "provider unavailable")
        }

        await store.send("continue here")

        #expect(store.actionError == "provider unavailable")
        #expect(store.providerSwitch.staged(for: "agent-1") == draft, "the draft stays for a retry")
        #expect(store.agent?.provider == "claude")
        #expect(!store.timeline.rows.contains(where: { $0.isPending }),
                "both the pending marker and bubble are rolled back")
        #expect(store.timeline.rows.allSatisfy {
            if case .providerSwitch = $0.item { return false } else { return true }
        })
    }

    /// A switch made before a turn starts cannot ride behind it without the queue feature: the
    /// send is held, the draft survives, and nothing optimistic is shown.
    @Test func aMidTurnSwitchIsHeldWithoutTheQueueFeature() async throws {
        let (store, client) = makeStore(
            try snapshot(provider: "claude"),
            try serverInfo(providerSwitching: true, agentMessageQueue: false))
        await store.handleStream(try turnStarted())
        #expect(store.isRunning)
        store.providerSwitch.stage(StagedProviderSwitch(provider: "codex"), for: "agent-1")

        await store.send("continue here")

        #expect(client.requests(AgentProviderSwitchRequest.self).isEmpty)
        #expect(client.requests(SendAgentMessageRequest.self).isEmpty)
        #expect(store.actionError == "The provider can change once this turn finishes.")
        #expect(store.providerSwitch.staged(for: "agent-1")?.provider == "codex")
        #expect(store.timeline.rows.isEmpty)

        // With `features.agentMessageQueue` the same send is queued behind the turn.
        let (queued, queuedClient) = makeStore(
            try snapshot(provider: "claude"),
            try serverInfo(providerSwitching: true, agentMessageQueue: true))
        await queued.handleStream(try turnStarted())
        queued.providerSwitch.stage(StagedProviderSwitch(provider: "codex"), for: "agent-1")
        queuedClient.on(AgentProviderSwitchRequest.self) { request in
            AgentProviderSwitchRequest.Response(
                requestId: request.requestId, agentId: request.agentId,
                accepted: true, agent: nil, error: nil)
        }

        await queued.send("continue here")
        #expect(queuedClient.requests(AgentProviderSwitchRequest.self).count == 1)
        #expect(queued.providerSwitch.staged(for: "agent-1") == nil)
    }

    @Test func withoutTheFeatureASendStaysAPlainMessage() async throws {
        let (store, client) = makeStore(
            try snapshot(provider: "claude"),
            try serverInfo(providerSwitching: false))
        store.providerSwitch.stage(StagedProviderSwitch(provider: "codex"), for: "agent-1")
        client.on(SendAgentMessageRequest.self) { request in
            try JSONDecoder().decode(
                SendAgentMessageRequest.Response.self,
                from: Data(
                    #"{"requestId":"\#(request.requestId)","agentId":"\#(request.agentId)","accepted":true,"error":null}"#
                        .utf8))
        }

        await store.send("hello")

        #expect(client.requests(AgentProviderSwitchRequest.self).isEmpty)
        #expect(client.requests(SendAgentMessageRequest.self).count == 1)
    }

    // MARK: expectedProvider

    @Test func settingsCarryExpectedProviderOnlyWithTheFeature() async throws {
        let info = try serverInfo(providerSwitching: true)
        let (store, client) = makeStore(try snapshot(provider: "claude"), info)
        client.on(SetAgentModeRequest.self) { _ in try Self.actionResponse() }
        client.on(SetAgentModelRequest.self) { _ in try Self.actionResponse() }
        client.on(SetAgentThinkingRequest.self) { _ in try Self.actionResponse() }
        client.on(SetAgentFeatureRequest.self) { _ in try Self.actionResponse() }

        await store.setMode("plan")
        await store.setModel("claude-sonnet-4")
        await store.setThinking("high")
        await store.setFeatureToggle(featureId: "fast_mode", value: true)

        #expect(client.requests(SetAgentModeRequest.self).last?.expectedProvider == "claude")
        #expect(client.requests(SetAgentModelRequest.self).last?.expectedProvider == "claude")
        #expect(client.requests(SetAgentThinkingRequest.self).last?.expectedProvider == "claude")
        #expect(client.requests(SetAgentFeatureRequest.self).last?.expectedProvider == "claude")

        let (legacy, legacyClient) = makeStore(
            try snapshot(provider: "claude"),
            try serverInfo(providerSwitching: false))
        legacyClient.on(SetAgentModeRequest.self) { _ in try Self.actionResponse() }
        await legacy.setMode("plan")
        #expect(legacyClient.requests(SetAgentModeRequest.self).last?.expectedProvider == nil)
    }
}
