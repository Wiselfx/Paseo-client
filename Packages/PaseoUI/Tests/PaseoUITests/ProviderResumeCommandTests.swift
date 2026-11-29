#if canImport(UIKit)
import Foundation
import PaseoStore
import Testing

@testable import PaseoUI

/// `ProviderResumeCommand`: the provider-native CLI strings upstream ships in
/// `provider-command-templates.ts`, and the session-id fallback order.
struct ProviderResumeCommandTests {
    @Test func templatesMatchUpstream() {
        #expect(
            ProviderResumeCommand.command(provider: "claude", sessionId: "s1")
                == "claude --resume s1")
        #expect(
            ProviderResumeCommand.command(provider: "codex", sessionId: "s1")
                == "codex resume s1")
        #expect(
            ProviderResumeCommand.command(provider: "hermes", sessionId: "s1")
                == "hermes --resume s1")
        #expect(ProviderResumeCommand.command(provider: "pi", sessionId: "s1") == "pi --session s1")
        #expect(
            ProviderResumeCommand.command(provider: "omp", sessionId: "s1") == "omp --session s1")
        #expect(
            ProviderResumeCommand.command(provider: "opencode", sessionId: "s1")
                == "opencode --session s1")
    }

    @Test func unknownProviderHasNoCommand() {
        #expect(ProviderResumeCommand.command(provider: "mystery", sessionId: "s1") == nil)
    }

    @Test func runtimeInfoWinsOverPersistence() throws {
        let agent = try decode(
            """
            {"id":"a1","provider":"claude","cwd":"/tmp","status":"idle",
             "createdAt":"2026-01-01","updatedAt":"2026-01-01",
             "availableModes":[],"pendingPermissions":[],
             "runtimeInfo":{"provider":"claude","sessionId":"live"},
             "persistence":{"provider":"claude","sessionId":"stored"}}
            """)
        #expect(agent.providerSessionId == "live")
        #expect(agent.resumeCommand == "claude --resume live")
    }

    @Test func persistenceIsTheFallback() throws {
        let agent = try decode(
            """
            {"id":"a1","provider":"opencode","cwd":"/tmp","status":"idle",
             "createdAt":"2026-01-01","updatedAt":"2026-01-01",
             "availableModes":[],"pendingPermissions":[],
             "runtimeInfo":{"provider":"opencode","sessionId":null},
             "persistence":{"provider":"opencode","sessionId":"stored"}}
            """)
        #expect(agent.providerSessionId == "stored")
        #expect(agent.resumeCommand == "opencode --session stored")
    }

    @Test func noSessionIdMeansNoCommand() throws {
        let agent = try decode(
            """
            {"id":"a1","provider":"claude","cwd":"/tmp","status":"idle",
             "createdAt":"2026-01-01","updatedAt":"2026-01-01",
             "availableModes":[],"pendingPermissions":[]}
            """)
        #expect(agent.providerSessionId == nil)
        #expect(agent.resumeCommand == nil)
    }

    /// Upstream's `if (!providerSessionId)` treats an empty id as missing; without this we would
    /// copy a bare `claude --resume `.
    @Test func emptyOrWhitespaceSessionIdIsMissing() throws {
        let empty = try decode(
            """
            {"id":"a1","provider":"claude","cwd":"/tmp","status":"idle",
             "createdAt":"2026-01-01","updatedAt":"2026-01-01",
             "availableModes":[],"pendingPermissions":[],
             "runtimeInfo":{"provider":"claude","sessionId":""}}
            """)
        #expect(empty.providerSessionId == nil)
        #expect(empty.resumeCommand == nil)

        let blank = try decode(
            """
            {"id":"a1","provider":"claude","cwd":"/tmp","status":"idle",
             "createdAt":"2026-01-01","updatedAt":"2026-01-01",
             "availableModes":[],"pendingPermissions":[],
             "runtimeInfo":{"provider":"claude","sessionId":null},
             "persistence":{"provider":"claude","sessionId":"   "}}
            """)
        #expect(blank.providerSessionId == nil)
        #expect(blank.resumeCommand == nil)
    }

    private func decode(_ json: String) throws -> AgentSnapshot {
        try JSONDecoder().decode(AgentSnapshot.self, from: Data(json.utf8))
    }
}
#endif
