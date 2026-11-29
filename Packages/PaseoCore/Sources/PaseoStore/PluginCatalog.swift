import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// Which order the plugin directory lists its listings in. "Popular" is the default, as upstream
/// (`plugins/gallery/listing.ts` `DirectorySort`).
public enum PluginDirectorySort: String, CaseIterable, Sendable, Identifiable, Hashable {
    case popular
    case recent
    case name

    public var id: String { rawValue }
}

/// The directory's presentation rules, kept out of the views so search, categories and sorting are
/// one implementation. Source: `packages/app/src/plugins/gallery/listing.ts` (verified against
/// `listing.test.ts`).
public enum PluginDirectory {
    /// The category value that stands for "every category". Not a registry slug.
    public static let allCategories = "all"

    /// The listing's name and description in the reader's language, falling back to the base
    /// language tag (e.g. `fr-CA` → `fr`), then to the registry's English fields.
    public static func text(
        _ listing: PluginListing, language: String
    ) -> (name: String, description: String) {
        let translation =
            listing.translations?[language] ?? listing.translations?[baseTag(language)]
        return (
            name: translation?.name ?? listing.name,
            description: translation?.description ?? listing.description
        )
    }

    public static func author(_ listing: PluginListing) -> String {
        listing.author.name ?? listing.author.github
    }

    /// The version a listing pins: the npm version, or the short Git commit.
    public static func version(_ listing: PluginListing) -> String? {
        if let version = listing.artifact.version { return version }
        guard let commit = listing.artifact.commit else { return nil }
        return String(commit.prefix(7))
    }

    /// Where a listing's code comes from: the npm package, or the repository.
    public static func source(_ listing: PluginListing) -> String {
        listing.artifact.package ?? listing.repository.url
    }

    enum MediaKind: Sendable, Hashable {
        case image
        case video
    }

    /// Whether a registry media entry is a video or an image, from its path extension.
    static func mediaKind(_ url: String) -> MediaKind {
        guard let ext = URL(string: url)?.pathExtension.lowercased() else { return .image }
        return ext == "mp4" || ext == "webm" ? .video : .image
    }

    /// Image media in display order. Videos are left to the website.
    public static func images(_ listing: PluginListing) -> [String] {
        listing.media.filter { mediaKind($0) == .image }
    }

    /// "1.1k" style counts: one decimal below ten thousand, whole thousands above.
    public static func formatInstalls(_ count: Int) -> String {
        if count < 1_000 { return String(count) }
        if count < 10_000 {
            let value = String(format: "%.1f", Double(count) / 1_000)
            return value.hasSuffix(".0") ? "\(value.dropLast(2))k" : "\(value)k"
        }
        return "\(Int((Double(count) / 1_000).rounded()))k"
    }

    public static func installsLabel(_ count: Int) -> String {
        count == 1 ? "1 install" : "\(formatInstalls(count)) installs"
    }

    /// The directory's listings that pass the filter, in the chosen order.
    public static func filtered(
        _ index: PluginRegistryIndex, query: String, category: String,
        sort: PluginDirectorySort, language: String
    ) -> [PluginListing] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matching = index.plugins.filter { listing in
            (category == allCategories || listing.categories.contains(category))
                && matches(listing, needle: needle, language: language)
        }
        switch sort {
        case .popular:
            return stableSort(matching) { ($0.installs ?? 0) > ($1.installs ?? 0) }
        case .recent:
            return stableSort(matching) { $0.updatedAt > $1.updatedAt }
        case .name:
            return stableSort(matching) {
                $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
        }
    }

    /// Featured listings that exist, in the maintainer's order. Unlisted IDs are skipped.
    public static func featured(_ index: PluginRegistryIndex) -> [PluginListing] {
        var byID: [String: PluginListing] = [:]
        for listing in index.plugins { byID[listing.id] = listing }
        return index.featured.compactMap { byID[$0] }
    }

    public static func categoryLabel(_ index: PluginRegistryIndex, slug: String) -> String {
        index.categories.first { $0.slug == slug }?.label ?? slug
    }

    /// The overview in the reader's language. Each translation replaces the English readme whole.
    /// Falls back through the base language tag like `text`, because the registry keys translations
    /// by base tag (`fr`) while the device reports a full tag (`fr-CA`).
    public static func overview(_ detail: PluginListingDetail, language: String) -> String {
        let overview =
            detail.overviewTranslations?[language]
            ?? detail.overviewTranslations?[baseTag(language)]
            ?? detail.readme
        return overview.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Helpers

    private static func matches(
        _ listing: PluginListing, needle: String, language: String
    ) -> Bool {
        guard !needle.isEmpty else { return true }
        let text = text(listing, language: language)
        let haystack = [text.name, text.description, listing.id, author(listing)]
            .joined(separator: "\n").lowercased()
        return haystack.contains(needle)
    }

    private static func baseTag(_ language: String) -> String {
        language.split(separator: "-").first.map(String.init) ?? language
    }

    /// Swift's `sorted` is not stable; upstream's `Array.sort` is. Keep equal entries in registry
    /// order so repeated searches never reshuffle them.
    private static func stableSort(
        _ items: [PluginListing], by areInIncreasingOrder: (PluginListing, PluginListing) -> Bool
    ) -> [PluginListing] {
        items.enumerated().sorted { lhs, rhs in
            if areInIncreasingOrder(lhs.element, rhs.element) { return true }
            if areInIncreasingOrder(rhs.element, lhs.element) { return false }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }
}

/// The plugin directory for one host: the registry index and listing details, cached for as long
/// as they are fresh. The daemon proxies the registry, so this never talks to the registry itself.
///
/// The directory changes when a maintainer publishes, not while someone browses, so it is cached
/// for ten minutes and a page that mounts inside that window does not fetch it again. Opening a
/// listing fetches its overview once and keeps it.
@MainActor @Observable
public final class PluginCatalog {
    public enum Phase: Sendable, Equatable {
        case idle
        case loading
        case ready
        case failed(String)
        /// The host predates `features.pluginRegistry` (daemon v0.16.0); it cannot list a directory.
        case unsupported
    }

    /// Whether the host advertises the registry. Three states so the page can tell "`server_info`
    /// has not arrived yet" from "this host predates the registry" (`Handshake.swift`: features are
    /// read in the store, never branched on in views, and a view must still react when they arrive).
    public enum Support: Sendable, Equatable {
        case unknown
        case supported
        case unsupported
    }

    public private(set) var phase: Phase = .idle
    public private(set) var index: PluginRegistryIndex?
    /// The last load failure, kept so a stale directory can show why it did not refresh. Cleared
    /// by the next success.
    public private(set) var error: String?
    public private(set) var support: Support = .unknown
    public var isSupported: Bool { support == .supported }
    public private(set) var details: [String: PluginListingDetail] = [:]
    public private(set) var detailErrors: [String: String] = [:]

    /// Upstream's `DIRECTORY_STALE_MS` (gallery/queries.ts).
    public static let staleness: TimeInterval = 10 * 60

    private let client: any DaemonClient
    private var lastLoadedAt: Date?
    private var detailLoadedAt: [String: Date] = [:]
    private var loadingDetailIDs: Set<String> = []

    public init(client: any DaemonClient) {
        self.client = client
    }

    /// Reads `features.pluginRegistry` once per `server_info`. A host without it can still have
    /// plugin management; only browsing the directory needs the registry flag.
    public func update(serverInfo info: ServerInfo?) {
        guard let info else { return }
        support = info.hasFeature("pluginRegistry") ? .supported : .unsupported
        if support == .unsupported {
            phase = .unsupported
        } else if case .unsupported = phase {
            phase = index == nil ? .idle : .ready
        }
    }

    /// Loads the directory when the cached copy is missing or older than `staleness`.
    public func loadIfNeeded() async {
        guard isSupported else { return }
        if index != nil, let lastLoadedAt,
            Date().timeIntervalSince(lastLoadedAt) < Self.staleness
        {
            return
        }
        await load()
    }

    @discardableResult
    public func load(force: Bool = false) async -> Bool {
        guard isSupported else {
            if support == .unsupported { phase = .unsupported }
            return false
        }
        if phase == .loading { return false }
        if !force, index != nil, let lastLoadedAt,
            Date().timeIntervalSince(lastLoadedAt) < Self.staleness
        {
            phase = .ready
            return true
        }

        phase = .loading
        if index == nil { error = nil }
        do {
            let response = try await client.send(PluginRegistryListRequest())
            index = response.index
            lastLoadedAt = Date()
            error = nil
            phase = .ready
            return true
        } catch {
            let message = Self.errorText(error)
            self.error = message
            // Data on screen wins over a failed refresh; only an empty directory fails.
            phase = index == nil ? .failed(message) : .ready
            return false
        }
    }

    public func listing(id: String) -> PluginListing? {
        index?.plugins.first { $0.id == id }
    }

    public func detail(for id: String) -> PluginListingDetail? {
        details[id]
    }

    public func detailError(for id: String) -> String? {
        detailErrors[id]
    }

    public func isLoadingDetail(_ id: String) -> Bool {
        loadingDetailIDs.contains(id)
    }

    /// One listing with its overview. A copy fetched within `staleness` is returned without a
    /// request unless `force`.
    @discardableResult
    public func loadDetail(id: String, force: Bool = false) async -> PluginListingDetail? {
        guard isSupported else { return nil }
        if !force, let cached = details[id], let loadedAt = detailLoadedAt[id],
            Date().timeIntervalSince(loadedAt) < Self.staleness
        {
            return cached
        }
        if loadingDetailIDs.contains(id) { return details[id] }

        loadingDetailIDs.insert(id)
        defer { loadingDetailIDs.remove(id) }
        do {
            let response = try await client.send(PluginRegistryGetRequest(id: id))
            details[id] = response.plugin
            detailLoadedAt[id] = Date()
            detailErrors[id] = nil
            return response.plugin
        } catch {
            detailErrors[id] = Self.errorText(error)
            return nil
        }
    }

    /// The daemon's own sentence when the error carries one (`ConnectionError` is a
    /// `LocalizedError`); otherwise the standard description.
    static func errorText(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let message = localized.errorDescription {
            return message
        }
        return error.localizedDescription
    }
}
