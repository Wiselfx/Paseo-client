import Foundation

// The plugin directory. The daemon proxies its configured registry (`plugin.registry.list` /
// `plugin.registry.get`, gated by `server_info.features.pluginRegistry`), so this client never
// fetches a registry itself: a host with a private registry shows that registry.
// Source: packages/protocol/src/plugin-registry.ts, packages/protocol/src/messages.ts
// (`PluginRegistryListRequestSchema`, `PluginRegistryGetRequestSchema`,
// `PluginRegistryListResponseSchema`, `PluginRegistryGetResponseSchema`).
//
// Listings reach apps through an open wire schema: the artifact's kind is an open String and
// unknown fields are ignored, so a registry that adds an artifact kind or bumps `schemaVersion`
// does not break Browse. The daemon drops a listing it cannot read instead of failing the index
// (gallery commit ef146bc62), so a decoding failure here is a single missing row, never a crash.

/// `PluginRegistryIndexSchema.registry`: the registry a host proxies, for display.
public struct PluginRegistryInfo: Sendable, Hashable, Decodable {
    public var name: String
    public var url: String
}

/// `PluginRegistryIndexSchema.categories[]`.
public struct PluginCategory: Sendable, Hashable, Decodable, Identifiable {
    public var slug: String
    public var label: String
    public var description: String?

    public var id: String { slug }
}

/// `PublishedPluginSchema.author`.
public struct PluginListingAuthor: Sendable, Hashable, Decodable {
    public var github: String
    public var name: String?
    public var npm: String?
}

/// `PublishedPluginSchema.repository`.
public struct PluginListingRepository: Sendable, Hashable, Decodable {
    public var url: String
    public var commit: String?
}

/// A listing's install artifact. The registry's schema is closed, but the host sends it open so an
/// app older than its host keeps listing plugins whose artifact kind it does not know; installs go
/// through the host by ID. Only `kind` is read here.
public struct PluginListingArtifact: Sendable, Hashable, Decodable {
    public var kind: String
    public var package: String?
    public var version: String?
    public var commit: String?
}

/// One language's override of a listing's name or description (`translations`).
public struct PluginListingTranslation: Sendable, Hashable, Decodable {
    public var name: String?
    public var description: String?
}

/// `PluginListingSchema`: one published plugin as the host sends it.
public struct PluginListing: Sendable, Hashable, Decodable, Identifiable {
    public var id: String
    public var name: String
    public var description: String
    public var translations: [String: PluginListingTranslation]?
    public var license: String?
    public var categories: [String]
    public var author: PluginListingAuthor
    public var repository: PluginListingRepository
    public var artifact: PluginListingArtifact
    public var icon: String?
    public var media: [String]
    public var submittedAt: String
    public var reviewedAt: String
    public var updatedAt: String
    public var publishedAt: String
    public var installs: Int?
}

/// `PluginListingDetailSchema`: a listing with its overview, for the listing's own page.
public struct PluginListingDetail: Sendable, Hashable, Decodable, Identifiable {
    /// The listing's own fields, decoded from the same flat object.
    public var listing: PluginListing
    public var readme: String
    /// The overview in other languages, keyed like `translations`. Each replaces `readme` whole.
    public var overviewTranslations: [String: String]?

    public var id: String { listing.id }

    private enum CodingKeys: String, CodingKey {
        case readme, overviewTranslations
    }

    public init(from decoder: Decoder) throws {
        listing = try PluginListing(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        readme = try container.decode(String.self, forKey: .readme)
        overviewTranslations = try container.decodeIfPresent(
            [String: String].self, forKey: .overviewTranslations)
    }
}

/// `PluginListingIndexSchema`: the host's directory.
public struct PluginRegistryIndex: Sendable, Hashable, Decodable {
    public var schemaVersion: Int
    public var registry: PluginRegistryInfo
    public var categories: [PluginCategory]
    public var plugins: [PluginListing]
    /// Plugin IDs the maintainer features, in display order. An ID may name an unlisted plugin.
    public var featured: [String]
    public var generatedAt: String
}

/// `plugin.registry.list.request` — the host's directory index.
public struct PluginRegistryListRequest: PaseoRequest {
    public static let type = "plugin.registry.list.request"
    public static let responseType = "plugin.registry.list.response"
    public typealias Response = PluginRegistryListResponse

    public var requestId = ""
    public init() {}
}

public struct PluginRegistryListResponse: Decodable, Sendable {
    public var requestId: String
    public var index: PluginRegistryIndex
}

/// `plugin.registry.get.request` — one listing with its overview.
public struct PluginRegistryGetRequest: PaseoRequest {
    public static let type = "plugin.registry.get.request"
    public static let responseType = "plugin.registry.get.response"
    public typealias Response = PluginRegistryGetResponse

    public var requestId = ""
    public var id: String

    public init(id: String) {
        self.id = id
    }
}

public struct PluginRegistryGetResponse: Decodable, Sendable {
    public var requestId: String
    public var plugin: PluginListingDetail
}
