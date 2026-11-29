#if canImport(UIKit)
import Foundation
import PaseoProtocol
import PaseoStore
import SwiftUI

/// Settings → Host → Plugins: the host's plugin directory (SN23). The daemon proxies its
/// configured registry, so a host with a private registry shows that registry; this client never
/// fetches one itself.
///
/// Browse lists the maintainer's featured listings, then the directory filtered by a search
/// query, a category and a sort. Opening a listing pushes `PluginListingPage`.
struct PluginGalleryPage: View {
    let session: HostSession

    @State private var query = ""
    @State private var category = PluginDirectory.allCategories
    @State private var sort: PluginDirectorySort = .popular
    @State private var visibleLimit = PluginGalleryPage.pageSize

    static let pageSize = 50

    private var catalog: PluginCatalog { session.pluginCatalog }
    private var language: String { Locale.preferredLanguages.first ?? "en" }
    private var isConnected: Bool {
        if case .connected = session.connection { return true }
        return false
    }

    var body: some View {
        PageList {
            statusSection
            if isConnected, let index = catalog.index {
                PluginFilterRow(index: index, category: $category, sort: $sort)
                if isBrowsingAll, !PluginDirectory.featured(index).isEmpty {
                    PluginFeaturedSection(index: index, language: language)
                }
                PluginListingSection(
                    index: index,
                    query: query,
                    category: category,
                    sort: sort,
                    language: language,
                    visibleLimit: $visibleLimit
                )
            }
        }
        .searchable(
            text: $query,
            placement: .navigationBarDrawer(displayMode: .always),
            prompt: "Search plugins"
        )
        .inlinePageTitle("Plugins")
        // Keyed on the store's support state: `server_info` can arrive after this page mounts, and
        // the store flips `.unknown` to `.supported` when it does, so the load runs then rather than
        // leaving the page on "Loading plugins…" forever.
        .task(id: catalog.support) {
            catalog.update(serverInfo: session.serverInfo)
            await catalog.loadIfNeeded()
        }
        .refreshable { await catalog.load(force: true) }
        .onChange(of: query) { _, _ in visibleLimit = Self.pageSize }
        .onChange(of: category) { _, _ in visibleLimit = Self.pageSize }
        .onChange(of: sort) { _, _ in visibleLimit = Self.pageSize }
    }

    /// Featured cards only when nothing narrows the list, as upstream does.
    private var isBrowsingAll: Bool {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && category == PluginDirectory.allCategories
    }

    /// Connection, host support, loading and failure, each in a full-width row above the list.
    @ViewBuilder private var statusSection: some View {
        if !isConnected {
            Section {
                InlineBanner(
                    .warning, title: "This host is offline",
                    message: "Reconnect to browse plugins."
                )
                .panelRow(Palette.background)
            }
        } else if catalog.support == .unsupported {
            Section {
                InlineBanner(
                    .warning, title: "Update this host to browse plugins",
                    message: "This host's daemon predates the plugin directory."
                )
                .panelRow(Palette.background)
            }
        } else if catalog.index != nil {
            if let error = catalog.error {
                Section {
                    InlineBanner(
                        .failure, title: "Couldn't refresh the plugin directory",
                        message: error,
                        action: ("Try again", retry)
                    )
                    .panelRow(Palette.background)
                }
            }
        } else if case .failed(let message) = catalog.phase {
            Section {
                InlineBanner(
                    .failure, title: "Couldn't load the plugin directory",
                    message: message,
                    action: ("Try again", retry)
                )
                .panelRow(Palette.background)
            }
        } else {
            Section {
                LoadingState("Loading plugins…")
                    .frame(height: 160)
                    .panelRow(Palette.background)
            }
        }
    }

    private func retry() {
        Task { await catalog.load(force: true) }
    }
}
#endif
