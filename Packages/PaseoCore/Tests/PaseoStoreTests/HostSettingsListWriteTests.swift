import Foundation
import PaseoFixtures
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// Serialized whole-list writes in `HostSettingsStore`: two quick custom-model or terminal-profile
/// edits must compose on the latest accepted list instead of overwriting each other, and a write
/// before the config loads must be refused (an unknown list reads as empty/defaults).
@Suite @MainActor
struct HostSettingsListWriteTests {
    private enum Fixtures {
        static let decoder = JSONDecoder()

        static func configResponse() throws -> GetDaemonConfigRequest.Response {
            try decoder.decode(
                SessionPayloadEnvelope<GetDaemonConfigRequest.Response>.self,
                from: Fixture.hostSettings("get_daemon_config_response")
            ).payload
        }

        static func patchResponse() throws -> SetDaemonConfigRequest.Response {
            try decoder.decode(
                SessionPayloadEnvelope<SetDaemonConfigRequest.Response>.self,
                from: Fixture.hostSettings("set_daemon_config_response")
            ).payload
        }
    }

    @Test func twoRapidAdditionalModelEditsCompose() async throws {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)
        var loaded = try Fixtures.configResponse()
        loaded.config.providers["opencode"]?.additionalModels = [
            DaemonProviderModel(id: "base", label: "Base")
        ]
        let served = loaded
        client.onSend(GetDaemonConfigRequest.self) { _ in served }
        await store.load()

        // A host that adopts the patch it was sent, like the daemon does.
        let template = try Fixtures.patchResponse()
        client.onSend(SetDaemonConfigRequest.self) { request in
            var response = template
            response.requestId = request.requestId
            response.config.providers["opencode"]?.additionalModels =
                request.config.providers?["opencode"]?.additionalModels
            return response
        }

        async let first = store.mutateAdditionalModels(provider: "opencode") {
            $0.append(DaemonProviderModel(id: "b", label: "B"))
        }
        async let second = store.mutateAdditionalModels(provider: "opencode") {
            $0.append(DaemonProviderModel(id: "c", label: "C"))
        }
        let results = await (first, second)

        #expect(results.0)
        #expect(results.1)
        let writes = client.requests(SetDaemonConfigRequest.self)
        #expect(writes.count == 2)
        let written = writes.compactMap {
            $0.config.providers?["opencode"]?.additionalModels?.map(\.id)
        }
        #expect(
            written == [["base", "b"], ["base", "b", "c"]]
                || written == [["base", "c"], ["base", "c", "b"]],
            "the second write must start from the list the first one adopted")
        #expect(
            Set(store.additionalModels(for: "opencode").map(\.id)) == ["base", "b", "c"],
            "both edits survive")
    }

    @Test func additionalModelWriteIsRefusedBeforeTheConfigLoads() async {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)

        let saved = await store.mutateAdditionalModels(provider: "opencode") {
            $0.append(DaemonProviderModel(id: "x", label: "X"))
        }

        #expect(!saved)
        #expect(store.error != nil)
        #expect(client.requests(SetDaemonConfigRequest.self).isEmpty,
                "writing an unread list would delete the host's models")
    }

    @Test func twoRapidTerminalProfileRemovalsCompose() async throws {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)
        var loaded = try Fixtures.configResponse()
        loaded.config.terminalProfiles = [
            TerminalProfile(id: "a", name: "A", command: "a"),
            TerminalProfile(id: "b", name: "B", command: "b"),
            TerminalProfile(id: "c", name: "C", command: "c"),
        ]
        let served = loaded
        client.onSend(GetDaemonConfigRequest.self) { _ in served }
        await store.load()

        let template = try Fixtures.patchResponse()
        client.onSend(SetDaemonConfigRequest.self) { request in
            var response = template
            response.requestId = request.requestId
            response.config.terminalProfiles = request.config.terminalProfiles
            return response
        }

        async let first = store.mutateTerminalProfiles { list in
            list.removeAll { $0.id == "a" }
        }
        async let second = store.mutateTerminalProfiles { list in
            list.removeAll { $0.id == "b" }
        }
        let results = await (first, second)

        #expect(results.0)
        #expect(results.1)
        let writes = client.requests(SetDaemonConfigRequest.self)
        #expect(writes.count == 2)
        #expect(writes.last?.config.terminalProfiles?.map(\.id) == ["c"],
                "the second removal starts from the list the first one adopted")
        #expect(store.terminalProfiles.map(\.id) == ["c"])
    }

    @Test func terminalProfileWriteIsRefusedBeforeTheConfigLoads() async {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)

        let saved = await store.mutateTerminalProfiles { $0.removeAll() }

        #expect(!saved)
        #expect(store.error != nil)
        #expect(client.requests(SetDaemonConfigRequest.self).isEmpty)
    }
}
