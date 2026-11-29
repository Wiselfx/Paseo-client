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
    /// Read from the live `server_info` rather than the store's copy, so the page never flashes
    /// "Update this host" in the moment between connecting and the store seeing the features.
    private var isSupported: Bool {
        session.serverInfo?.hasFeature("pluginRegistry") ?? false
    }

    var body: some View {
        PageList {
            statusSection
            if isConnected, isSupported, let index = catalog.index {
                if isBrowsingAll, !PluginDirectory.featured(index).isEmpty {
                    PluginFeaturedSection(index: index, language: language)
                }
                PluginFilterRow(index: index, category: $category, sort: $sort)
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
        .task {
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
        } else if !isSupported {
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

// MARK: - Featured

/// Every featured listing in a swipeable row, in the maintainer's order.
private struct PluginFeaturedSection: View {
    let index: PluginRegistryIndex
    let language: String

    var body: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Space.md) {
                    ForEach(PluginDirectory.featured(index)) { listing in
                        PluginFeaturedCard(listing: listing, language: language)
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.sm)
            }
            .panelRow()
        } header: {
            PageSectionHeader("Featured")
        }
    }
}

/// A featured listing: its first image, icon, name, description and install count.
private struct PluginFeaturedCard: View {
    let listing: PluginListing
    let language: String

    private var text: (name: String, description: String) {
        PluginDirectory.text(listing, language: language)
    }

    private var meta: String {
        var parts = [PluginDirectory.author(listing)]
        if let installs = listing.installs { parts.append(PluginDirectory.installsLabel(installs)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationLink(value: SettingsRoute.pluginListing(listing.id)) {
            VStack(alignment: .leading, spacing: 0) {
                media
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.sm) {
                        PluginIconTile(listing: listing, size: 32)
                        Text(text.name)
                            .font(.paseo(.body, weight: .medium))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                    }
                    Text(text.description)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(2)
                    Text(meta)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.tertiaryInk)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.md)
            }
            .frame(width: 240, alignment: .leading)
            .background(Palette.panel, in: .rect(cornerRadius: Radius.md))
            .clipShape(.rect(cornerRadius: Radius.md))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.md)
                    .strokeBorder(Palette.cardBorder, lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: Radius.md))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityLabel([text.name, text.description, meta].joined(separator: ". "))
    }

    @ViewBuilder private var media: some View {
        if let image = PluginDirectory.images(listing).first, let url = URL(string: image) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    Palette.chip
                }
            }
            .frame(height: 96)
            .frame(maxWidth: .infinity)
            .clipped()
        }
    }
}

// MARK: - Filters

/// The category and sort menus. Both are `Picker`s inside a `Menu`, so VoiceOver reads the chosen
/// value and the menu marks it.
private struct PluginFilterRow: View {
    let index: PluginRegistryIndex
    @Binding var category: String
    @Binding var sort: PluginDirectorySort

    private var categoryLabel: String {
        category == PluginDirectory.allCategories
            ? "All categories"
            : PluginDirectory.categoryLabel(index, slug: category)
    }

    private var sortLabel: String {
        switch sort {
        case .popular: "Most installed"
        case .recent: "Recently updated"
        case .name: "Name"
        }
    }

    var body: some View {
        Section {
            HStack(spacing: Space.sm) {
                Menu {
                    Picker("Category", selection: $category) {
                        Text("All categories").tag(PluginDirectory.allCategories)
                        ForEach(index.categories) { entry in
                            Text(entry.label).tag(entry.slug)
                        }
                    }
                } label: {
                    PluginFilterLabel(title: "Category", value: categoryLabel)
                }
                Menu {
                    Picker("Sort", selection: $sort) {
                        ForEach(PluginDirectorySort.allCases) { option in
                            Text(label(option)).tag(option)
                        }
                    }
                } label: {
                    PluginFilterLabel(title: "Sort", value: sortLabel)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.sm)
            .panelRow()
        }
    }

    private func label(_ option: PluginDirectorySort) -> String {
        switch option {
        case .popular: "Most installed"
        case .recent: "Recently updated"
        case .name: "Name"
        }
    }
}

/// A filter's trigger: "Category: All categories" with a disclosure glyph.
private struct PluginFilterLabel: View {
    let title: String
    let value: String

    var body: some View {
        HStack(spacing: Space.xs) {
            Text("\(title): \(value)")
                .font(.paseo(.footnote, weight: .medium))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
            Image(systemName: "chevron.down")
                .font(.glyph(.small, weight: .semibold))
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.sm)
        .background(Palette.chip, in: .capsule)
        .contentShape(.capsule)
    }
}

// MARK: - Listings

/// The filtered directory in pages: the registry has hundreds of listings, and rendering them all
/// makes typing in search lag. A new query, category or sort starts again at the first page.
private struct PluginListingSection: View {
    let index: PluginRegistryIndex
    let query: String
    let category: String
    let sort: PluginDirectorySort
    let language: String
    @Binding var visibleLimit: Int

    private var listings: [PluginListing] {
        PluginDirectory.filtered(
            index, query: query, category: category, sort: sort, language: language)
    }

    private var shown: [PluginListing] {
        Array(listings.prefix(visibleLimit))
    }

    private var title: String {
        category == PluginDirectory.allCategories
            ? "All plugins"
            : PluginDirectory.categoryLabel(index, slug: category)
    }

    var body: some View {
        Section {
            if shown.isEmpty {
                EmptyState(title: "No plugins match")
                    .frame(minHeight: 160)
                    .panelRow(Palette.background)
            } else {
                ForEach(shown) { listing in
                    PluginListingRow(listing: listing, language: language)
                }
                if listings.count > visibleLimit {
                    Button {
                        visibleLimit += PluginGalleryPage.pageSize
                    } label: {
                        Text("Show more")
                            .frame(maxWidth: .infinity, minHeight: Metrics.hitSize)
                    }
                    .panelRow(Palette.background)
                }
            }
        } header: {
            PageSectionHeader(title)
        }
    }
}

/// One directory listing: icon, name, description and the author / install count line. The whole
/// row pushes the listing's page.
private struct PluginListingRow: View {
    let listing: PluginListing
    let language: String

    private var text: (name: String, description: String) {
        PluginDirectory.text(listing, language: language)
    }

    private var meta: String {
        var parts = [PluginDirectory.author(listing)]
        if let installs = listing.installs { parts.append(PluginDirectory.installsLabel(installs)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        NavigationLink(value: SettingsRoute.pluginListing(listing.id)) {
            HStack(spacing: Space.md) {
                PluginIconTile(listing: listing, size: 40)
                VStack(alignment: .leading, spacing: 2) {
                    Text(text.name)
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text(text.description)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                    Text(meta)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.tertiaryInk)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: Metrics.hitSize)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .panelRow()
    }
}

// MARK: - Icon

/// A listing's icon, or its initial on a neutral tile when it has none (or the image cannot load).
struct PluginIconTile: View {
    let listing: PluginListing
    var size: CGFloat = 40

    private var initial: String {
        PluginDirectory.text(listing, language: "en").name.first
            .map { String($0).uppercased() } ?? "?"
    }

    var body: some View {
        content
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: Radius.sm, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .strokeBorder(Palette.cardBorder, lineWidth: 0.5)
            }
            .accessibilityHidden(true)
    }

    @ViewBuilder private var content: some View {
        if let icon = listing.icon, let url = URL(string: icon) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    placeholder
                }
            }
        } else {
            placeholder
        }
    }

    private var placeholder: some View {
        ZStack {
            Palette.chip
            Text(initial)
                .font(.paseo(.callout, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
        }
    }
}
#endif
