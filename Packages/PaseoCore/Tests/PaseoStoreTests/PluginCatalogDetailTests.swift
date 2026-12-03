import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// d131b54230: the gallery warms a listing on press, and the page loads it again on appear.
/// The catalog's cache and in-flight set make that exactly one `plugin.registry.get`.
@Suite @MainActor
struct PluginCatalogDetailTests {
    /// Decoded inside `FakeDaemonClient`'s nonisolated handler, so it must not be actor-isolated.
    private nonisolated static let detailJSON = Data(
        """
        {
          "requestId": "",
          "plugin": {
            "id": "acme.demo",
            "name": "Demo",
            "description": "A demo plugin",
            "categories": ["tools"],
            "author": { "github": "acme" },
            "repository": { "url": "https://github.com/acme/demo" },
            "artifact": { "kind": "npm", "package": "@acme/demo" },
            "media": [],
            "submittedAt": "2026-01-01T00:00:00Z",
            "reviewedAt": "2026-01-01T00:00:00Z",
            "updatedAt": "2026-01-01T00:00:00Z",
            "publishedAt": "2026-01-01T00:00:00Z",
            "readme": "# Demo\\n\\nA demo plugin."
          }
        }
        """.utf8)

    private static func serverInfo() throws -> ServerInfo {
        try JSONDecoder().decode(
            ServerInfo.self,
            from: JSONSerialization.data(withJSONObject: [
                "serverId": "srv_PLUGIN_FIXTURE",
                "hostname": "fixture-host",
                "version": "0.17.4",
                "protocolVersion": 1,
                "features": ["pluginRegistry": true],
            ]))
    }

    @Test("press-in then appear sends one plugin.registry.get")
    func pressThenAppearIsDeduplicated() async throws {
        let client = FakeDaemonClient()
        client.on(PluginRegistryGetRequest.self) { _ in
            try JSONDecoder().decode(PluginRegistryGetResponse.self, from: Self.detailJSON)
        }
        let catalog = PluginCatalog(client: client)
        catalog.update(serverInfo: try Self.serverInfo())
        #expect(catalog.isSupported)

        async let pressed: PluginListingDetail? = catalog.loadDetail(id: "acme.demo")
        async let appeared: PluginListingDetail? = catalog.loadDetail(id: "acme.demo")
        let results = await (pressed, appeared)

        #expect(results.0?.readme == "# Demo\n\nA demo plugin.")
        // The second call either joins the in-flight load (nil while it waits) or reads the
        // cache the first filled; either way it must not send a second request.
        #expect(results.1 == nil || results.1?.readme == "# Demo\n\nA demo plugin.")
        #expect(client.requests(PluginRegistryGetRequest.self).count == 1)
    }

    @Test("a second load inside the stale window reads the cache")
    func cachedDetailDoesNotRefetch() async throws {
        let client = FakeDaemonClient()
        client.on(PluginRegistryGetRequest.self) { _ in
            try JSONDecoder().decode(PluginRegistryGetResponse.self, from: Self.detailJSON)
        }
        let catalog = PluginCatalog(client: client)
        catalog.update(serverInfo: try Self.serverInfo())

        _ = await catalog.loadDetail(id: "acme.demo")
        _ = await catalog.loadDetail(id: "acme.demo")
        #expect(client.requests(PluginRegistryGetRequest.self).count == 1)
    }
}
