import Foundation
import PaseoProtocol
import Testing

/// SN23: the directory wire schema. A host newer than the app sends an open artifact `kind` and a
/// bumped `schemaVersion`; unknown fields are ignored so Browse keeps working instead of failing the
/// whole index (gallery commit ef146bc62).
@Suite
struct PluginRegistryWireTests {
    private static let listing = """
    {
      "id": "acme/widget",
      "name": "Widget",
      "description": "A widget",
      "translations": {"fr": {"name": "Le widget"}},
      "categories": ["dev"],
      "author": {"github": "acme"},
      "repository": {"url": "https://github.com/acme/widget"},
      "artifact": {"kind": "wasm-component", "package": "acme/widget", "vendorField": true},
      "media": ["https://x/a.png"],
      "submittedAt": "2026-01-01T00:00:00.000Z",
      "reviewedAt": "2026-01-01T00:00:00.000Z",
      "updatedAt": "2026-01-01T00:00:00.000Z",
      "publishedAt": "2026-01-01T00:00:00.000Z"
    }
    """

    @Test func decodesAnOpenArtifactAndForwardCompatibleSchema() throws {
        let json = """
        {
          "requestId": "registry-1",
          "index": {
            "schemaVersion": 2,
            "registry": {"name": "Paseo", "url": "https://registry.example"},
            "categories": [],
            "plugins": [\(Self.listing)],
            "featured": ["acme/widget"],
            "generatedAt": "2026-01-01T00:00:00.000Z",
            "unrecognisedIndexField": {"ignored": true}
          }
        }
        """
        let response = try JSONDecoder().decode(
            PluginRegistryListResponse.self, from: Data(json.utf8))
        #expect(response.requestId == "registry-1")
        #expect(response.index.schemaVersion == 2)
        #expect(response.index.plugins.first?.artifact.kind == "wasm-component")
        #expect(response.index.plugins.first?.artifact.package == "acme/widget")
        #expect(response.index.featured == ["acme/widget"])
    }

    @Test func decodesADetailWithItsOverviewTranslations() throws {
        let json = """
        {
          "requestId": "registry-2",
          "plugin": {
            "id": "acme/widget",
            "name": "Widget",
            "description": "A widget",
            "categories": ["dev"],
            "author": {"github": "acme"},
            "repository": {"url": "https://github.com/acme/widget"},
            "artifact": {"kind": "npm", "package": "acme/widget"},
            "media": [],
            "submittedAt": "2026-01-01T00:00:00.000Z",
            "reviewedAt": "2026-01-01T00:00:00.000Z",
            "updatedAt": "2026-01-01T00:00:00.000Z",
            "publishedAt": "2026-01-01T00:00:00.000Z",
            "readme": "English",
            "overviewTranslations": {"fr": "Apercu"}
          }
        }
        """
        let response = try JSONDecoder().decode(
            PluginRegistryGetResponse.self, from: Data(json.utf8))
        #expect(response.plugin.id == "acme/widget")
        #expect(response.plugin.readme == "English")
        #expect(response.plugin.overviewTranslations?["fr"] == "Apercu")
    }

    @Test func requestTypesMatchTheDaemonProtocol() {
        #expect(PluginRegistryListRequest.type == "plugin.registry.list.request")
        #expect(PluginRegistryListRequest.responseType == "plugin.registry.list.response")
        #expect(PluginRegistryGetRequest.type == "plugin.registry.get.request")
        #expect(PluginRegistryGetRequest.responseType == "plugin.registry.get.response")
    }
}
