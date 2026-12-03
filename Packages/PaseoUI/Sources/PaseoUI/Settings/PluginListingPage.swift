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

    @Environment(\.toast) private var toast
    @Environment(\.openURL) private var openURL
    @State private var confirmsInstall = false
    @State private var confirmsUninstall = false

    private var catalog: PluginCatalog { session.pluginCatalog }
    private var install: PluginInstallStore { session.pluginInstall }
    private var language: String { Locale.preferredLanguages.first ?? "en" }

    /// The installed plugin this listing installed, when it came from the registry.
    private var installedPlugin: PluginListItem? {
        install.plugin(forListing: listingID)
    }

    private var pluginsOff: Bool { install.pluginsAreKnown && !install.pluginsAreOn }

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
                installSection(listing)
                PluginMediaStrip(urls: PluginDirectory.images(listing))
                // Details stays above the overview (review of d131b54230): a README can be many
                // screens tall, so no fixed placeholder can match it. With nothing below the
                // overview, its arrival cannot move anything the reader is looking at.
                details(listing)
                overview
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
        .task {
            install.update(serverInfo: session.serverInfo)
            // The install confirmation tells the user whether plugins are off, so it needs the
            // config; SettingsRoot normally loads it, but a failed load gets one more try here.
            if session.hostSettings.config == nil, session.hostSettings.phase != .loading {
                await session.hostSettings.load()
            }
            await install.loadIfNeeded()
            await install.loadUpdatesIfNeeded()
        }
        .refreshable {
            await catalog.loadDetail(id: listingID, force: true)
            await install.load(force: true)
            await install.loadUpdates()
        }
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

    /// Install, update or uninstall where the user is looking. Every install and uninstall asks
    /// first: the plugin's code comes from the listing, and plugins run unsandboxed on the host.
    @ViewBuilder private func installSection(_ listing: PluginListing) -> some View {
        let installed = installedPlugin
        let installOperation = install.operation(for: listing.id)
        let updateOperation = installed.flatMap { install.operation(for: $0.id) }
        Section {
            VStack(alignment: .leading, spacing: Space.md) {
                if let installed {
                    if let preview = install.updatePreview(for: installed.id) {
                        updateButton(preview, plugin: installed)
                    }
                    Button(role: .destructive) {
                        confirmsUninstall = true
                    } label: {
                        Text("Uninstall")
                            .frame(maxWidth: .infinity)
                    }
                    // Irreversible and potentially large: failure ink with white text, and the
                    // button holds its progress from the confirmation until the removal settles.
                    .buttonStyle(.paseoDestructive(isWorking: install.isRemoving(installed.id)))
                    .disabled(install.isRemoving(installed.id))
                    .accessibilityLabel("Uninstall \(installed.displayName)")
                    .confirmationDialog(
                        "Remove \(installed.displayName)?",
                        isPresented: $confirmsUninstall,
                        titleVisibility: .visible
                    ) {
                        Button("Remove", role: .destructive) {
                            Task { await removePlugin(installed) }
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(
                            installed.installation == nil
                                ? "This plugin is a local folder; removing it keeps the folder on the host."
                                : "This deletes the plugin's downloaded copy from the host."
                        )
                    }
                    if let status = updateOperation?.status, case .failed(let message) = status {
                        InlineBanner(.failure, title: "Couldn't update", message: message)
                    }
                } else {
                    Button {
                        confirmsInstall = true
                    } label: {
                        Text(installLabel(installOperation))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.paseoPrimary(isWorking: installOperation?.isRunning == true))
                    .disabled(installOperation?.isRunning == true)
                    .accessibilityLabel(
                        "Install \(PluginDirectory.text(listing, language: language).name)")
                    .confirmationDialog(
                        "Install \(PluginDirectory.text(listing, language: language).name)?",
                        isPresented: $confirmsInstall,
                        titleVisibility: .visible
                    ) {
                        Button("Install") { installListing(listing) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(installMessage(listing))
                    }
                    if let status = installOperation?.status, case .failed(let message) = status {
                        InlineBanner(
                            .failure, title: "Couldn't install", message: message,
                            action: ("Try again", { confirmsInstall = true })
                        )
                    }
                }
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .panelRow(Palette.background)
        } header: {
            PageSectionHeader("Manage")
        }
    }

    private func updateButton(_ preview: PluginUpdatePreview, plugin: PluginListItem) -> some View {
        let operation = install.operation(for: plugin.id)
        let running = operation?.isRunning == true
        let failed: Bool = {
            if let status = operation?.status, case .failed = status { return true }
            return false
        }()
        return Button {
            applyUpdate(preview)
        } label: {
            Text(running ? "Updating…" : (failed ? "Retry update" : "Update"))
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.paseoPrimary(isWorking: running))
        .disabled(running || preview.proposal == nil)
        .accessibilityLabel("Update \(plugin.displayName)")
    }

    private func installLabel(_ operation: PluginInstallStore.Operation?) -> String {
        if operation?.isRunning == true { return "Installing…" }
        if let status = operation?.status, case .failed = status { return "Retry install" }
        return "Install"
    }

    private func installMessage(_ listing: PluginListing) -> String {
        var lines = [
            "From \(PluginDirectory.author(listing)) · \(PluginDirectory.source(listing))"
        ]
        if let version = PluginDirectory.version(listing) { lines.append("Version \(version)") }
        lines.append(
            pluginsOff
                ? "Plugins are off on this host, so the plugin won't run until plugins are turned on. Plugins run unsandboxed."
                : "Plugins run unsandboxed on the host."
        )
        return lines.joined(separator: "\n")
    }

    private func installListing(_ listing: PluginListing) {
        Task { await runInstall(listing) }
    }

    private func runInstall(_ listing: PluginListing) async {
        let plugin = await install.install(source: listing.id, subject: listing.id)
        if let plugin { toast?.show("Installed \(plugin.displayName)") }
    }

    private func removePlugin(_ plugin: PluginListItem) async {
        if await install.remove(plugin.id) {
            toast?.show("Removed \(plugin.displayName)")
        } else {
            toast?.show(install.actionError ?? "Couldn't remove the plugin.")
        }
    }

    private func applyUpdate(_ preview: PluginUpdatePreview) {
        Task { await runUpdate(preview) }
    }

    private func runUpdate(_ preview: PluginUpdatePreview) async {
        guard let proposal = preview.proposal else { return }
        await install.applyUpdates([proposal])
        if install.operation(for: preview.id) == nil, let plugin = install.plugin(id: preview.id) {
            toast?.show("Updated \(plugin.displayName)")
        }
    }

    @ViewBuilder private var overview: some View {
        if let detail = catalog.detail(for: listingID),
            !PluginDirectory.overview(detail, language: language).isEmpty
        {
            Section {
                PluginOverviewMarkdown(
                    source: PluginDirectory.overview(detail, language: language)
                )
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.md)
                // The overview is the last section, so its height is free; the floor only keeps a
                // short README from shrinking the page's bottom under a reader already scrolled
                // there, matching the skeleton the reader saw while it loaded.
                .frame(minHeight: PluginOverviewSkeleton.minimumHeight, alignment: .topLeading)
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
                // The failure takes the loaded overview's slot, so the page's end holds still.
                .frame(minHeight: PluginOverviewSkeleton.minimumHeight, alignment: .top)
                .panelRow(Palette.background)
            }
        } else if catalog.isLoadingDetail(listingID) {
            Section {
                PluginOverviewSkeleton()
                    .panelRow(Palette.background)
            }
        }
    }

    private func details(_ listing: PluginListing) -> some View {
        Section {
            if let installed = installedPlugin, let installation = installed.installation {
                ListRow(
                    title: "Installed",
                    accessory: .value(PluginSources.formatInstallation(installation))
                ).panelRow()
            }
            if let version = PluginDirectory.version(listing) {
                ListRow(title: "Version", accessory: .value(version)).panelRow()
            }
            ListRow(title: "Source", accessory: .value(PluginDirectory.source(listing))).panelRow()
            if let license = listing.license {
                ListRow(title: "License", accessory: .value(license)).panelRow()
            }
            ListRow(
                title: "Updated", accessory: .value(updatedText(listing.updatedAt))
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

    /// The registry sends an ISO-8601 timestamp; show a locale-aware date instead of a raw
    /// `yyyy-mm-dd` slice.
    private func updatedText(_ timestamp: String) -> String {
        guard let date = PaseoDate.parse(timestamp) else { return timestamp }
        return date.formatted(date: .abbreviated, time: .omitted)
    }
}
#endif
