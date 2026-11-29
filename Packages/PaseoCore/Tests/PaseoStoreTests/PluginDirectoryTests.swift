import Foundation
import PaseoProtocol
import Testing

@testable import PaseoStore

/// SN23: the directory's presentation rules, ported from upstream's `gallery/listing.test.ts`:
/// translation fallback, stable sorts, install formatting, image filtering and featured order.
/// Each listing is decoded from the wire shape (`PluginListingSchema`) because the model is
/// decode-only, so the tests also exercise the production decoder.
@Suite
struct PluginDirectoryTests {
    private nonisolated static func jsonString(_ value: String) -> String {
        "\"\(value)\""
    }

    private nonisolated static func listingJSON(
        id: String = "acme/widget",
        name: String = "Widget",
        description: String = "A widget",
        categories: String = #"["dev"]"#,
        installs: String = "null",
        updatedAt: String = "2026-01-01T00:00:00.000Z",
        media: String = "[]",
        translations: String = "null",
        github: String = "acme",
        readme: String = "The readme",
        overviewTranslations: String = "null"
    ) -> String {
        """
        {
          "id": \(jsonString(id)),
          "name": \(jsonString(name)),
          "description": \(jsonString(description)),
          "translations": \(translations),
          "license": null,
          "categories": \(categories),
          "author": {"github": \(jsonString(github)), "name": null, "npm": null},
          "repository": {"url": \(jsonString("https://github.com/\(github)/\(id)")), "commit": null},
          "artifact": {"kind": "npm", "package": \(jsonString(id)), "version": "1.2.3", "commit": null},
          "icon": null,
          "media": \(media),
          "submittedAt": "2026-01-01T00:00:00.000Z",
          "reviewedAt": "2026-01-01T00:00:00.000Z",
          "updatedAt": \(jsonString(updatedAt)),
          "publishedAt": "2026-01-01T00:00:00.000Z",
          "installs": \(installs),
          "readme": \(jsonString(readme)),
          "overviewTranslations": \(overviewTranslations)
        }
        """
    }

    private nonisolated static func listing(_ json: String) throws -> PluginListing {
        try JSONDecoder().decode(PluginListing.self, from: Data(json.utf8))
    }

    private nonisolated static func detail(_ json: String) throws -> PluginListingDetail {
        try JSONDecoder().decode(PluginListingDetail.self, from: Data(json.utf8))
    }

    private nonisolated static func index(
        _ plugins: [String], featured: [String] = []
    ) throws -> PluginRegistryIndex {
        let featuredJSON = "[" + featured.map { Self.jsonString($0) }.joined(separator: ",") + "]"
        let json = """
        {
          "schemaVersion": 1,
          "registry": {"name": "Paseo", "url": "https://registry.example"},
          "categories": [{"slug": "dev", "label": "Developer", "description": null}],
          "plugins": [\(plugins.joined(separator: ","))],
          "featured": \(featuredJSON),
          "generatedAt": "2026-01-01T00:00:00.000Z"
        }
        """
        return try JSONDecoder().decode(PluginRegistryIndex.self, from: Data(json.utf8))
    }

    @Test func installCountsMatchUpstream() {
        #expect(PluginDirectory.formatInstalls(0) == "0")
        #expect(PluginDirectory.formatInstalls(999) == "999")
        #expect(PluginDirectory.formatInstalls(1_000) == "1k")
        #expect(PluginDirectory.formatInstalls(1_100) == "1.1k")
        #expect(PluginDirectory.formatInstalls(9_999) == "10k")
        #expect(PluginDirectory.formatInstalls(10_000) == "10k")
        #expect(PluginDirectory.formatInstalls(12_345) == "12k")
        #expect(PluginDirectory.installsLabel(0) == "0 installs")
        #expect(PluginDirectory.installsLabel(1) == "1 install")
        #expect(PluginDirectory.installsLabel(1_100) == "1.1k installs")
    }

    @Test func textFallsBackThroughTheBaseLanguageTag() throws {
        let listing = try Self.listing(
            Self.listingJSON(translations: #"{"fr":{"name":"Le widget","description":"Un widget"}}"#))
        let french = PluginDirectory.text(listing, language: "fr-CA")
        #expect(french.name == "Le widget")
        #expect(french.description == "Un widget")
        let german = PluginDirectory.text(listing, language: "de")
        #expect(german.name == "Widget")
        #expect(german.description == "A widget")
    }

    @Test func overviewFallsBackThroughTheBaseLanguageTag() throws {
        let detail = try Self.detail(
            Self.listingJSON(readme: "English", overviewTranslations: #"{"fr":"Apercu"}"#))
        #expect(PluginDirectory.overview(detail, language: "fr-CA") == "Apercu")
        #expect(PluginDirectory.overview(detail, language: "de") == "English")
    }

    @Test func popularSortUsesInstallsAndKeepsTiesInRegistryOrder() throws {
        let index = try Self.index([
            Self.listingJSON(id: "acme/a", installs: "10"),
            Self.listingJSON(id: "acme/b", installs: "10"),
            Self.listingJSON(id: "acme/c", installs: "5"),
        ])
        let ids = PluginDirectory.filtered(
            index, query: "", category: PluginDirectory.allCategories, sort: .popular, language: "en"
        ).map(\.id)
        #expect(ids == ["acme/a", "acme/b", "acme/c"])
    }

    @Test func recentSortUsesTheLatestUpdateFirst() throws {
        let index = try Self.index([
            Self.listingJSON(id: "acme/a", updatedAt: "2026-01-01T00:00:00.000Z"),
            Self.listingJSON(id: "acme/b", updatedAt: "2026-03-01T00:00:00.000Z"),
            Self.listingJSON(id: "acme/c", updatedAt: "2026-02-01T00:00:00.000Z"),
        ])
        let ids = PluginDirectory.filtered(
            index, query: "", category: PluginDirectory.allCategories, sort: .recent, language: "en"
        ).map(\.id)
        #expect(ids == ["acme/b", "acme/c", "acme/a"])
    }

    @Test func nameSortIsCaseInsensitive() throws {
        let index = try Self.index([
            Self.listingJSON(id: "acme/a", name: "Gamma"),
            Self.listingJSON(id: "acme/b", name: "alpha"),
            Self.listingJSON(id: "acme/c", name: "Beta"),
        ])
        let ids = PluginDirectory.filtered(
            index, query: "", category: PluginDirectory.allCategories, sort: .name, language: "en"
        ).map(\.id)
        #expect(ids == ["acme/b", "acme/c", "acme/a"])
    }

    @Test func categoryAndQueryNarrowTheList() throws {
        let index = try Self.index([
            Self.listingJSON(id: "acme/a", name: "Widget", categories: #"["dev"]"#),
            Self.listingJSON(id: "acme/b", name: "Painter", categories: #"["design"]"#),
        ])
        let development = PluginDirectory.filtered(
            index, query: "  WIDGET  ", category: "dev", sort: .popular, language: "en")
        #expect(development.map(\.id) == ["acme/a"])
        let design = PluginDirectory.filtered(
            index, query: "", category: "design", sort: .popular, language: "en")
        #expect(design.map(\.id) == ["acme/b"])
    }

    @Test func imagesExcludeVideos() throws {
        let listing = try Self.listing(
            Self.listingJSON(media: #"["https://x/a.png","https://x/b.mp4","https://x/c.webm","https://x/d.jpg"]"#))
        #expect(PluginDirectory.images(listing) == ["https://x/a.png", "https://x/d.jpg"])
    }

    @Test func featuredKeepsMaintainerOrderAndSkipsUnlistedIDs() throws {
        let index = try Self.index(
            [Self.listingJSON(id: "acme/a"), Self.listingJSON(id: "acme/b")],
            featured: ["acme/b", "acme/missing", "acme/a"])
        #expect(PluginDirectory.featured(index).map(\.id) == ["acme/b", "acme/a"])
    }
}
