import Foundation
import PaseoFixtures
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// SN25: the host-wide plugin switch and each plugin's own switch. Upstream shows neither a toast
/// for a row switch nor a write of any other plugin field; a failed global save leaves the switch
/// where it was.
@Suite @MainActor
struct PluginToggleTests {
    private enum Fixtures {
        static let decoder = JSONDecoder()

        static func payload<T: Decodable & Sendable>(_ name: String, as type: T.Type) throws -> T {
            try decoder.decode(
                SessionPayloadEnvelope<T>.self, from: Fixture.hostSettings(name)
            ).payload
        }

        static func decode<T: Decodable & Sendable>(_ type: T.Type, _ json: String) throws -> T {
            try decoder.decode(type, from: Data(json.utf8))
        }

        static func pluginJSON(id: String = "example", enabled: Bool) -> String {
            """
            {"id":"\(id)","name":"Example","path":"/plugins/\(id)","enabled":\(enabled),\
            "status":"\(enabled ? "running" : "disabled")"}
            """
        }

        static func pluginList(enabled: Bool) throws -> PluginListRequest.Response {
            try decode(
                PluginListRequest.Response.self,
                """
                {"requestId":"list","plugins":[\(pluginJSON(enabled: enabled))]}
                """)
        }

        static func enableResponse(enabled: Bool) throws -> PluginEnableRequest.Response {
            try decode(
                PluginEnableRequest.Response.self,
                """
                {"requestId":"enable","plugin":\(pluginJSON(enabled: enabled))}
                """)
        }

        static func disableResponse(enabled: Bool) throws -> PluginDisableRequest.Response {
            try decode(
                PluginDisableRequest.Response.self,
                """
                {"requestId":"disable","plugin":\(pluginJSON(enabled: enabled))}
                """)
        }

        static func catalogChanged(pluginID: String = "example") -> Data {
            Data(
                """
                {"message":{"type":"status","payload":\
                {"status":"plugin_catalog_changed","pluginId":"\(pluginID)"}}}
                """.utf8)
        }
    }

    /// `handle` launches the refetch as a Task; wait for the fake answer to land.
    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    private func makeStore() throws -> (FakeDaemonClient, HostSettingsStore, PluginInstallStore) {
        let client = FakeDaemonClient()
        let settings = HostSettingsStore(client: client)
        let store = PluginInstallStore(client: client, hostSettings: settings)
        var info = try Fixtures.payload("server_info", as: ServerInfo.self)
        info.features = ["pluginManagement": .bool(true)]
        store.update(serverInfo: info)
        return (client, settings, store)
    }

    @Test func aRowSwitchSendsTheMatchingRequestAndAdoptsTheAnswer() async throws {
        let (client, _, store) = try makeStore()
        client.onSend(PluginListRequest.self) { _ in try Fixtures.pluginList(enabled: true) }
        await store.load()

        client.onSend(PluginDisableRequest.self) { _ in try Fixtures.disableResponse(enabled: false) }
        let disabled = await store.setEnabled(false, pluginID: "example")

        #expect(disabled)
        #expect(store.plugin(id: "example")?.enabled == false)
        #expect(store.plugin(id: "example")?.status == .disabled)
        #expect(client.requests(PluginDisableRequest.self).map(\.pluginId) == ["example"])
        #expect(client.requests(PluginEnableRequest.self).isEmpty, "disabling never sends enable")
        #expect(store.actionError == nil)

        client.onSend(PluginEnableRequest.self) { _ in try Fixtures.enableResponse(enabled: true) }
        let enabled = await store.setEnabled(true, pluginID: "example")

        #expect(enabled)
        #expect(store.plugin(id: "example")?.enabled == true)
        #expect(store.plugin(id: "example")?.status == .running)
        #expect(client.requests(PluginEnableRequest.self).map(\.pluginId) == ["example"])
    }

    @Test func aFailedRowSwitchKeepsTheRowAndShowsTheError() async throws {
        let (client, _, store) = try makeStore()
        client.onSend(PluginListRequest.self) { _ in try Fixtures.pluginList(enabled: true) }
        await store.load()

        client.onSend(PluginDisableRequest.self) { _ in
            throw FakeDaemonClient.FakeError.noHandler(PluginDisableRequest.type)
        }
        let disabled = await store.setEnabled(false, pluginID: "example")

        #expect(!disabled)
        #expect(store.plugin(id: "example")?.enabled == true, "the daemon never answered")
        #expect(store.toggleError(for: "example") != nil, "the row can explain the snapped-back switch")
        #expect(store.actionError == nil, "a toggle failure does not double-report in the shared banner")
        #expect(!store.isToggling("example"))

        // The next successful toggle clears the error from the row.
        client.onSend(PluginDisableRequest.self) { _ in try Fixtures.disableResponse(enabled: false) }
        _ = await store.setEnabled(false, pluginID: "example")
        #expect(store.toggleError(for: "example") == nil)
    }

    @Test func theGlobalSwitchWritesOnlyPluginsEnabled() async throws {
        let (client, settings, store) = try makeStore()
        var loadedConfig = try Fixtures.payload("get_daemon_config_response", as: GetDaemonConfigRequest.Response.self)
        loadedConfig.config.pluginsEnabled = true
        let loaded = loadedConfig
        client.onSend(GetDaemonConfigRequest.self) { _ in loaded }
        await settings.load()
        #expect(store.pluginsAreOn)

        var patchedConfig = try Fixtures.payload("set_daemon_config_response", as: SetDaemonConfigRequest.Response.self)
        patchedConfig.config.pluginsEnabled = false
        let patched = patchedConfig
        client.onSend(SetDaemonConfigRequest.self) { _ in patched }

        let saved = await store.setPluginsEnabled(false)

        #expect(saved)
        #expect(!store.pluginsAreOn)
        #expect(store.pluginsEnabledError == nil)
        let sent = try #require(client.requests(SetDaemonConfigRequest.self).first)
        #expect(sent.config.pluginsEnabled == false)
        #expect(sent.config.appendSystemPrompt == nil, "the switch must not smuggle other fields")
        #expect(sent.config.agentProfiles == nil)
        #expect(sent.config.providers == nil)
    }

    @Test func pluginsStayOffUntilTheUserTurnsThemOn() async throws {
        let (client, settings, store) = try makeStore()
        var loadedConfig = try Fixtures.payload("get_daemon_config_response", as: GetDaemonConfigRequest.Response.self)
        loadedConfig.config.pluginsEnabled = false
        let loaded = loadedConfig
        client.onSend(GetDaemonConfigRequest.self) { _ in loaded }
        await settings.load()

        #expect(!store.pluginsAreOn)
        #expect(client.requests(SetDaemonConfigRequest.self).isEmpty)
    }

    @Test func aFailedGlobalSwitchStaysOffAndShowsTheError() async throws {
        let (client, settings, store) = try makeStore()
        var loadedConfig = try Fixtures.payload("get_daemon_config_response", as: GetDaemonConfigRequest.Response.self)
        loadedConfig.config.pluginsEnabled = false
        let loaded = loadedConfig
        client.onSend(GetDaemonConfigRequest.self) { _ in loaded }
        await settings.load()

        client.onSend(SetDaemonConfigRequest.self) { _ in
            throw FakeDaemonClient.FakeError.noHandler(SetDaemonConfigRequest.type)
        }
        let saved = await store.setPluginsEnabled(true)

        #expect(!saved)
        #expect(!store.pluginsAreOn)
        #expect(store.pluginsEnabledError != nil)
        #expect(!store.isSavingPluginsEnabled)

        store.clearPluginsEnabledError()
        #expect(store.pluginsEnabledError == nil)
    }

    @Test func theGlobalSwitchRefreshesTheRowsItGates() async throws {
        let (client, settings, store) = try makeStore()
        var loadedConfig = try Fixtures.payload("get_daemon_config_response", as: GetDaemonConfigRequest.Response.self)
        loadedConfig.config.pluginsEnabled = false
        let loaded = loadedConfig
        client.onSend(GetDaemonConfigRequest.self) { _ in loaded }
        await settings.load()

        client.onSend(PluginListRequest.self) { _ in try Fixtures.pluginList(enabled: true) }
        var patchedConfig = try Fixtures.payload("set_daemon_config_response", as: SetDaemonConfigRequest.Response.self)
        patchedConfig.config.pluginsEnabled = true
        let patched = patchedConfig
        client.onSend(SetDaemonConfigRequest.self) { _ in patched }

        let saved = await store.setPluginsEnabled(true)

        #expect(saved)
        #expect(
            client.requests(PluginListRequest.self).count == 1,
            "the switch reads the list back so its effect on the rows is not stale")
        #expect(store.plugin(id: "example")?.status == .running)
    }

    @Test func aCatalogChangedEventRefreshesTheList() async throws {
        let (client, _, store) = try makeStore()
        client.onSend(PluginListRequest.self) { _ in try Fixtures.pluginList(enabled: false) }

        store.handle(messageType: "status", raw: Fixtures.catalogChanged())
        await waitUntil { store.plugin(id: "example")?.status == .disabled }

        #expect(client.requests(PluginListRequest.self).count == 1)
        #expect(store.plugin(id: "example")?.status == .disabled)
    }
}
