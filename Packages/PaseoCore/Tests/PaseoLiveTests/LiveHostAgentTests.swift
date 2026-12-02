import Foundation
import PaseoProtocol
import PaseoStore
import Testing

/// The full agent path with the daemon's keyless development provider (`mock`):
/// catalogue → create → open conversation → send → receive a reply → archive.
///
/// The workflow starts the daemon with `PASEO_NODE_ENV=development`, which is what registers
/// `mock`. It is a pure in-process provider, so no credential or provider binary is needed.
@MainActor
extension LiveHostSuite {
    @Test("create, send, receive a reply, archive")
    func agentLifecycle() async throws {
        let host = try await LiveHostConnection.open()
        defer { host.close() }

        let repo = try LiveHostRepo.make()
        let workspace = try await liveHostMakeWorkspace(host.session, repo: repo)

        let models = try await liveHostWaitForProvider(
            host.session, provider: "mock", cwd: workspace.cwd)
        #expect(!models.isEmpty, "the mock provider reported no models")
        let model = try #require(
            models.first { $0.id == "ten-second-stream" } ?? models.first,
            "the mock provider reported no selectable model")
        #expect(host.session.agentControl.provider("mock")?.status == .ready)

        var createdAgentId: String?
        do {
            let created = await host.session.agentControl.createAgent(
                cwd: workspace.cwd,
                workspaceId: workspace.id,
                provider: "mock",
                model: model.id,
                modeId: "load-test",
                title: "Live host agent")
            let agentId = try #require(
                created,
                "createAgent failed: \(host.session.agentControl.actionError ?? "no reason")")
            createdAgentId = agentId

            let store = host.session.conversation(for: agentId)
            try await liveHostWait(for: "the conversation to load", timeout: .seconds(30)) {
                store.phase == .ready
            }

            await store.send("Say hello world")
            #expect(store.actionError == nil, "send failed: \(store.actionError ?? "")")
            try await liveHostWait(for: "the turn to start", timeout: .seconds(20)) {
                store.isRunning
            }
            try await liveHostWait(for: "the turn to finish", timeout: .seconds(120)) {
                !store.isRunning
            }

            try await liveHostWait(for: "an assistant reply", timeout: .seconds(15)) {
                !liveHostAssistantText(store.turns).isEmpty
            }
            try await liveHostWait(for: "the completed turn row", timeout: .seconds(15)) {
                store.turns.contains { $0.phase == .completed }
            }
            let reply = liveHostAssistantText(store.turns)
            #expect(store.turns.count >= 1, "the conversation reported no turns")
            #expect(!reply.isEmpty, "no assistant text in \(store.turns.count) turns")

            let archived = await host.session.agentLifecycle.archive(agentId: agentId)
            #expect(archived, "archive failed: \(host.session.agentLifecycle.actionError ?? "no reason")")
            createdAgentId = nil
            try await liveHostWait(for: "the agent to leave the active list") {
                !host.session.agents.contains { $0.id == agentId }
            }
            host.session.closeConversation(agentId)
        } catch {
            // Best effort: never leave a live agent behind.
            if let createdAgentId {
                _ = await host.session.agentLifecycle.archive(agentId: createdAgentId)
            }
            throw error
        }
    }
}
