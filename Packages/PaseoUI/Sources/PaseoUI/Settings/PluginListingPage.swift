#if canImport(UIKit)
import Foundation
import PaseoProtocol
import PaseoStore
import SwiftUI

/// One directory listing's page: what the plugin is, its overview, and the facts about where it
/// came from. The listing comes from the directory already loaded by `PluginGalleryPage`; only the
/// overview waits for `plugin.registry.get`.
struct PluginListingPage: View {
    let session: HostSession
    let listingID: String

    @Environment(\.openURL) private var openURL

    private var catalog: PluginCatalog { session.pluginCatalog }
    private var language: String { Locale.preferredLanguages.first ?? "en" }

    /// The listing from the directory index, or from the detail response when the index no longer
    /// carries it (a link opened after the directory changed).
    private var listing: PluginListing? {
        catalog.listing(id: listingID) ?? catalog.detail(for: listingID)?.listing
    }

    private var title: String {
        listing.map { PluginDirectory.text($0, language: language).name } ?? "Plugin"
    }

    var body: some View {
        PageList {
            if let listing {
                header(listing)
                PluginMediaStrip(urls: PluginDirectory.images(listing))
                overview
                details(listing)
            } else if let error = catalog.detailError(for: listingID) {
                Section {
                    InlineBanner(
                        .failure, title: "Couldn't load this plugin", message: error,
                        action: ("Try again", retry)
                    )
                    .panelRow(Palette.background)
                }
            } else if catalog.isLoadingDetail(listingID) {
                Section {
                    LoadingState("Loading plugin…")
                        .frame(height: 160)
                        .panelRow(Palette.background)
                }
            } else {
                Section {
                    EmptyState(
                        title: "Plugin not found",
                        message: "This listing is no longer in the directory."
                    )
                    .frame(minHeight: 160)
                    .panelRow(Palette.background)
                }
            }
        }
        .inlinePageTitle(title)
        .task { await catalog.loadDetail(id: listingID) }
        .refreshable { await catalog.loadDetail(id: listingID, force: true) }
    }

    private func header(_ listing: PluginListing) -> some View {
        let text = PluginDirectory.text(listing, language: language)
        var parts = [PluginDirectory.author(listing)]
        if let installs = listing.installs { parts.append(PluginDirectory.installsLabel(installs)) }
        if let slug = listing.categories.first {
            parts.append(catalog.index.map { PluginDirectory.categoryLabel($0, slug: slug) } ?? slug)
        }
        return Section {
            HStack(alignment: .top, spacing: Space.md) {
                PluginIconTile(listing: listing, size: 56)
                VStack(alignment: .leading, spacing: Space.xs) {
                    Text(text.name)
                        .font(.paseo(.headline))
                        .foregroundStyle(Palette.ink)
                    Text(text.description)
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.secondaryInk)
                    Text(parts.joined(separator: " · "))
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.tertiaryInk)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(Space.lg)
            .panelRow(Palette.background)
        }
    }

    @ViewBuilder private var overview: some View {
        if let detail = catalog.detail(for: listingID),
            !PluginDirectory.overview(detail, language: language).isEmpty
        {
            Section {
                ClaudeMarkdownView(PluginDirectory.overview(detail, language: language)) { action in
                    if case .openLink(let url) = action { openURL(url) }
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.md)
                .panelRow(Palette.background)
            } header: {
                PageSectionHeader("Overview")
            }
        } else if let error = catalog.detailError(for: listingID), catalog.detail(for: listingID) == nil {
            Section {
                InlineBanner(
                    .failure, title: "Couldn't load this plugin's overview", message: error,
                    action: ("Try again", retry)
                )
                .panelRow(Palette.background)
            }
        } else if catalog.isLoadingDetail(listingID) {
            Section {
                LoadingState("Loading overview…")
                    .frame(height: 120)
                    .panelRow(Palette.background)
            }
        }
    }

    private func details(_ listing: PluginListing) -> some View {
        Section {
            if let version = PluginDirectory.version(listing) {
                ListRow(title: "Version", accessory: .value(version)).panelRow()
            }
            ListRow(title: "Source", accessory: .value(PluginDirectory.source(listing))).panelRow()
            if let license = listing.license {
                ListRow(title: "License", accessory: .value(license)).panelRow()
            }
            ListRow(
                title: "Updated", accessory: .value(String(listing.updatedAt.prefix(10)))
            ).panelRow()
            ListRow(
                title: "Repository", accessory: .value(hostPath(listing.repository.url)),
                action: openRepository(listing.repository.url)
            ).panelRow()
        } header: {
            PageSectionHeader("Details")
        }
    }

    private func retry() {
        Task { await catalog.loadDetail(id: listingID, force: true) }
    }

    /// Opening the repository, when the registry's URL parses. Upstream renders it as an
    /// `ExternalLink`; a malformed URL leaves the row inert rather than trapping.
    private func openRepository(_ url: String) -> (() -> Void)? {
        guard let url = URL(string: url) else { return nil }
        return { openURL(url) }
    }

    private func hostPath(_ url: String) -> String {
        url.replacingOccurrences(of: "https://", with: "")
    }
}
#endif
