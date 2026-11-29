import Foundation
import PaseoFixtures
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// ST35: the host-wide metadata generation instructions editor is COMPAT-gated on
/// `features.metadataGenerationInstructions` (daemon v0.18.0). A save carries `instructions`
/// alone, so the configured metadata model survives.
@Suite @MainActor
struct HostSettingsMetadataTests {
    private enum Fixtures {
        static let decoder = JSONDecoder()

        static func payload<T: Decodable & Sendable>(_ name: String, as type: T.Type) throws -> T {
            try decoder.decode(
                SessionPayloadEnvelope<T>.self, from: Fixture.hostSettings(name)
            ).payload
        }

        static func serverInfo() throws -> ServerInfo {
            try payload("server_info", as: ServerInfo.self)
        }

        static func configResponse() throws -> GetDaemonConfigRequest.Response {
            try payload("get_daemon_config_response", as: GetDaemonConfigRequest.Response.self)
        }

        static func patchResponse() throws -> SetDaemonConfigRequest.Response {
            try payload("set_daemon_config_response", as: SetDaemonConfigRequest.Response.self)
        }
    }

    /// An old host does not report the feature, so the instructions row stays hidden rather than
    /// offering an editor whose patch the daemon would drop.
    @Test func theEditorIsGatedOnTheHostFeature() throws {
        let store = HostSettingsStore(client: FakeDaemonClient())

        var info = try Fixtures.serverInfo()
        info.features = ["metadataGenerationInstructions": .bool(true)]
        store.serverInfoChanged(info)
        #expect(store.supportsMetadataInstructions)

        info.features = ["resumeOnStartupSetting": .bool(true)]
        store.serverInfoChanged(info)
        #expect(!store.supportsMetadataInstructions)

        info.features = nil
        store.serverInfoChanged(info)
        #expect(!store.supportsMetadataInstructions)
    }

    /// Saving instructions must not send a provider list: the daemon merges the two fields
    /// independently and a nil `providers` leaves the saved model in place.
    @Test func savingInstructionsKeepsTheConfiguredProviders() async throws {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)
        let loaded = try Fixtures.configResponse()
        client.onSend(GetDaemonConfigRequest.self) { _ in loaded }
        await store.load()

        var response = try Fixtures.patchResponse()
        response.config.metadataGeneration = .init(
            providers: [DaemonConfig.StructuredGenerationProvider(provider: "claude", model: "haiku")],
            instructions: "Write in Simplified Chinese.")
        let served = response
        client.onSend(SetDaemonConfigRequest.self) { _ in served }

        var patch = DaemonConfigPatch()
        patch.metadataGeneration = .init(instructions: "Write in Simplified Chinese.")
        let saved = await store.save(patch)

        #expect(saved)
        let sent = try #require(client.requests(SetDaemonConfigRequest.self).last)
        #expect(sent.config.metadataGeneration?.instructions == "Write in Simplified Chinese.")
        #expect(sent.config.metadataGeneration?.providers == nil)
        #expect(store.config?.metadataGeneration?.instructions == "Write in Simplified Chinese.")
        #expect(store.config?.metadataGeneration?.providers.first?.model == "haiku")
    }

    /// Clearing the text sends an empty string and the daemon removes the key; the adopted
    /// config then reads as no instructions.
    @Test func clearingInstructionsAdoptsTheDaemonsConfig() async throws {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)
        var loaded = try Fixtures.configResponse()
        loaded.config.metadataGeneration = .init(instructions: "Write in Simplified Chinese.")
        let served = loaded
        client.onSend(GetDaemonConfigRequest.self) { _ in served }
        await store.load()

        var response = try Fixtures.patchResponse()
        response.config.metadataGeneration = .init()
        let patchServed = response
        client.onSend(SetDaemonConfigRequest.self) { _ in patchServed }

        var patch = DaemonConfigPatch()
        patch.metadataGeneration = .init(instructions: "")
        let saved = await store.save(patch)

        #expect(saved)
        let sent = try #require(client.requests(SetDaemonConfigRequest.self).last)
        #expect(sent.config.metadataGeneration?.instructions == "")
        #expect(store.config?.metadataGeneration?.instructions == nil)
    }
}
