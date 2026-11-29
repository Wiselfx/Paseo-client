import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// SN26: the per-plugin logs fetch. The daemon keeps a bounded tail and gates the request behind
/// `features.pluginLogs`, which is optional on older `server_info`, so an old host must be sent
/// nothing. `sequence` identifies a line after the oldest ones are dropped, so the store keeps the
/// daemon's order instead of relying on position.
@Suite @MainActor
struct PluginLogsTests {
    private static func serverInfo(features: [String: Bool]) throws -> ServerInfo {
        let object: [String: Any] = [
            "serverId": "srv_LOGS_FIXTURE",
            "hostname": "fixture-host",
            "version": "0.16.0",
            "protocolVersion": 1,
            "features": features,
        ]
        return try JSONDecoder().decode(
            ServerInfo.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private static func response(
        pluginId: String, entries: String
    ) throws -> PluginLogsGetRequest.Response {
        let envelope = """
        {"type":"session","message":{"type":"plugin.logs.get.response","payload":\
        {"requestId":"r","pluginId":"\(pluginId)","entries":\(entries)}}}
        """
        return try JSONDecoder().decode(
            SessionPayloadEnvelope<PluginLogsGetRequest.Response>.self,
            from: Data(envelope.utf8)).payload
    }

    @Test func loadsTheCapturedTailOldestFirst() async throws {
        let client = FakeDaemonClient()
        let store = PluginLogsStore(client: client)
        store.update(serverInfo: try Self.serverInfo(features: ["pluginLogs": true]))
        let response = try Self.response(
            pluginId: "review",
            entries: """
            [{"sequence":11,"timestamp":"2026-08-16T12:00:00.000Z","stream":"stdout","message":"ready"},
             {"sequence":12,"timestamp":"2026-08-16T12:00:01.000Z","stream":"stderr","message":"failed"}]
            """)
        client.on(PluginLogsGetRequest.self) { _ in response }

        await store.load(pluginID: "review")

        #expect(store.phase == .ready)
        #expect(store.entries.map(\.sequence) == [11, 12])
        #expect(store.entries.last?.stream == .stderr)
        #expect(client.requests(PluginLogsGetRequest.self).map(\.pluginId) == ["review"])
    }

    @Test func anOlderHostSendsNothing() async throws {
        let client = FakeDaemonClient()
        let store = PluginLogsStore(client: client)
        store.update(serverInfo: try Self.serverInfo(features: ["pluginManagement": true]))

        await store.load(pluginID: "review")

        #expect(store.phase == .unsupported)
        #expect(store.entries.isEmpty)
        #expect(client.requests(PluginLogsGetRequest.self).isEmpty)
    }

    @Test func aReadFailureStaysOnThePlugin() async throws {
        let client = FakeDaemonClient()
        let store = PluginLogsStore(client: client)
        store.update(serverInfo: try Self.serverInfo(features: ["pluginLogs": true]))
        client.on(PluginLogsGetRequest.self) { _ in
            throw FakeDaemonClient.FakeError.noHandler("plugin.logs.get.request")
        }

        await store.load(pluginID: "review")

        guard case .failed(let message) = store.phase else {
            Issue.record("expected a failed phase")
            return
        }
        #expect(!message.isEmpty)
        #expect(store.pluginID == "review")
    }
}
