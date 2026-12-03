#if canImport(UIKit)
import Foundation
import PaseoProtocol
import PaseoStore
import SwiftUI

/// Settings → Host → Plugins: the host's plugin directory (SN23) and the on/off switches for the
/// host and for every installed plugin (SN25). The daemon proxies its configured registry, so a
/// host with a private registry shows that registry; this client never fetches one itself.
///
/// Browse lists the maintainer's featured listings, then the directory filtered by a search
/// query, a category and a sort. Opening a listing pushes `PluginListingPage`.
struct PluginGalleryPage: View {
    let session: HostSession

    @Environment(\.toast) private var toast
    @State private var query = ""
    @State private var category = PluginDirectory.allCategories
    @State private var sort: PluginDirectorySort = .popular
    @State private var visibleLimit = PluginGalleryPage.pageSize
    @State private var showingSourceInstall = false
    @State private var removalTarget: PluginListItem?
    @State private var showsRemoval = false

    static let pageSize = 50

    private var catalog: PluginCatalog { session.pluginCatalog }
    private var install: PluginInstallStore { session.pluginInstall }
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
    /// Managing plugins needs its own gate; browsing the directory is separate.
    private var canManage: Bool {
        session.serverInfo?.hasFeature("pluginManagement") ?? false
    }

    var body: some View {
        PageList {
            statusSection
            if isConnected, canManage {
                PluginsGlobalSwitchSection(session: session)
                manageSection
            }
            if isConnected, isSupported, let index = catalog.index {
                PluginFilterRow(index: index, category: $category, sort: $sort)
                if isBrowsingAll, !PluginDirectory.featured(index).isEmpty {
                    PluginFeaturedSection(session: session, index: index, language: language)
                }
                PluginListingSection(
                    session: session,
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
            install.update(serverInfo: session.serverInfo)
            // The install confirmation tells the user whether plugins are off, so it needs the
            // config; SettingsRoot normally loads it, but a failed load gets one more try here.
            if session.hostSettings.config == nil, session.hostSettings.phase != .loading {
                await session.hostSettings.load()
            }
            session.pluginLogs.update(serverInfo: session.serverInfo)
            await catalog.loadIfNeeded()
            await install.loadIfNeeded()
            await install.loadUpdatesIfNeeded()
        }
        .refreshable {
            await catalog.load(force: true)
            await install.load(force: true)
            await install.loadUpdates()
        }
        .sheet(isPresented: $showingSourceInstall) {
            PluginSourceInstallSheet(session: session)
        }
        .confirmationDialog(
            removalTarget.map { "Remove \($0.displayName)?" } ?? "Remove plugin?",
            isPresented: $showsRemoval,
            titleVisibility: .visible
        ) {
            if let target = removalTarget {
                Button("Remove", role: .destructive) {
                    Task { await removePlugin(target) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                removalTarget?.installation == nil
                    ? "This plugin is a local folder; removing it keeps the folder on the host."
                    : "This deletes the plugin's downloaded copy from the host."
            )
        }
        .onChange(of: query) { _, _ in visibleLimit = Self.pageSize }
        .onChange(of: category) { _, _ in visibleLimit = Self.pageSize }
        .onChange(of: sort) { _, _ in visibleLimit = Self.pageSize }
    }

    /// Install from a typed source and the installed plugin list with update / uninstall. The
    /// list is the management side of the directory: a plugin installed by source is not a
    /// listing, so this is the only place it can be removed.
    @ViewBuilder private var manageSection: some View {
        if install.supportsSourceInstall || !install.plugins.isEmpty
            || install.actionError != nil || install.updatesError != nil
        {
            Section {
                if let error = install.actionError {
                    InlineBanner(
                        .failure, title: "Couldn't change this plugin", message: error,
                        action: ("Dismiss", { install.clearActionError() })
                    )
                    .panelRow(Palette.background)
                }
                if let error = install.updatesError {
                    InlineBanner(.warning, title: "Couldn't check for updates", message: error)
                        .panelRow(Palette.background)
                }
                if install.plugins.isEmpty {
                    EmptyState(
                        title: "No plugins installed",
                        message: install.supportsSourceInstall
                            ? "Install one from the directory below, or from a source."
                            : "Install one from the directory below."
                    )
                    .frame(minHeight: 120)
                    .panelRow(Palette.background)
                } else {
                    ForEach(install.plugins) { plugin in
                        PluginInstalledRow(
                            plugin: plugin,
                            operation: install.operation(for: plugin.id),
                            isRemoving: install.isRemoving(plugin.id),
                            isToggling: install.isToggling(plugin.id),
                            toggleError: install.toggleError(for: plugin.id),
                            updatePreview: install.updatePreview(for: plugin.id),
                            onToggle: { enabled in toggle(plugin, enabled: enabled) },
                            onUpdate: applyUpdate,
                            onRemove: {
                                removalTarget = plugin
                                showsRemoval = true
                            }
                        )
                    }
                }
                if install.supportsSourceInstall {
                    Button {
                        showingSourceInstall = true
                    } label: {
                        Label("Install from source…", systemImage: "plus")
                            .frame(
                                maxWidth: .infinity, minHeight: Metrics.hitSize,
                                alignment: .leading)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.paseoRow)
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.sm)
                    .panelRow(Palette.background)
                }
            } header: {
                PageSectionHeader("Installed")
            }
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

    private func removePlugin(_ plugin: PluginListItem) async {
        if await install.remove(plugin.id) {
            toast?.show("Removed \(plugin.displayName)")
        } else {
            toast?.show(install.actionError ?? "Couldn't remove the plugin.")
        }
    }

    /// A plugin switch sends no toast on success; the row it answers with is the feedback. A
    /// failure surfaces on that row (`toggleError`), not only in the shared banner above the list.
    private func toggle(_ plugin: PluginListItem, enabled: Bool) {
        Haptics.selection()
        Task { await install.setEnabled(enabled, pluginID: plugin.id) }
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

// MARK: - Featured

/// Every featured listing in a swipeable row, in the maintainer's order.
private struct PluginFeaturedSection: View {
    let session: HostSession
    let index: PluginRegistryIndex
    let language: String

    var body: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: Space.md) {
                    ForEach(PluginDirectory.featured(index)) { listing in
                        PluginFeaturedCard(
                            session: session, listing: listing, language: language)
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
    let session: HostSession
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
        .buttonStyle(PressInWarmStyle(warm: warmDetail))
        .accessibilityElement(children: .combine)
        .accessibilityLabel([text.name, text.description, meta].joined(separator: ". "))
    }

    /// Warm the overview on press-in (d131b54230), so the request starts before the listing page
    /// pushes and its own `onAppear` load can join the in-flight one instead of starting late.
    private func warmDetail() {
        Task { await session.pluginCatalog.loadDetail(id: listing.id) }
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
    let session: HostSession
    let index: PluginRegistryIndex
    let query: String
    let category: String
    let sort: PluginDirectorySort
    let language: String
    @Binding var visibleLimit: Int

    private var title: String {
        category == PluginDirectory.allCategories
            ? "All plugins"
            : PluginDirectory.categoryLabel(index, slug: category)
    }

    var body: some View {
        // Filter once per evaluation: the previous computed properties re-ran the registry
        // filter three or more times per body pass while scrolling.
        let listings = PluginDirectory.filtered(
            index, query: query, category: category, sort: sort, language: language)
        let shown = Array(listings.prefix(visibleLimit))
        return Section {
            if shown.isEmpty {
                EmptyState(title: "No plugins match")
                    .frame(minHeight: 160)
                    .panelRow(Palette.background)
            } else {
                ForEach(shown) { listing in
                    PluginListingRow(session: session, listing: listing, language: language)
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

/// One directory listing: icon, name, description and the author / install count line. The row
/// pushes the listing's page; the trailing control installs it or uninstalls it without leaving
/// the list. The control is a sibling of the `NavigationLink`, not inside it, so a tap on it does
/// not also push (the `ProvidersPage` row pattern).
private struct PluginListingRow: View {
    let session: HostSession
    let listing: PluginListing
    let language: String

    @Environment(\.toast) private var toast
    @State private var confirmsInstall = false
    @State private var confirmsUninstall = false

    private var install: PluginInstallStore { session.pluginInstall }
    private var installed: PluginListItem? { install.plugin(forListing: listing.id) }
    private var operation: PluginInstallStore.Operation? { install.operation(for: listing.id) }
    /// Only claim plugins are off once the host config says so; an unloaded config is unknown.
    private var pluginsOff: Bool { install.pluginsAreKnown && !install.pluginsAreOn }

    private var text: (name: String, description: String) {
        PluginDirectory.text(listing, language: language)
    }

    private var meta: String {
        var parts = [PluginDirectory.author(listing)]
        if let installs = listing.installs { parts.append(PluginDirectory.installsLabel(installs)) }
        return parts.joined(separator: " · ")
    }

    private var installLabel: String {
        if operation?.isRunning == true { return "Installing…" }
        if let status = operation?.status, case .failed = status { return "Retry" }
        return "Install"
    }

    /// A failed install shows in the row the user tapped, as upstream's `PluginRow` does.
    private var installFailure: String? {
        if let status = operation?.status, case .failed(let message) = status { return message }
        return nil
    }

    var body: some View {
        HStack(spacing: 0) {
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
                        if let installFailure {
                            Text(installFailure)
                                .font(.paseo(.caption))
                                .foregroundStyle(Palette.failureInk)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.md)
                .frame(minHeight: Metrics.hitSize)
                .contentShape(.rect)
            }
            .buttonStyle(PressInWarmStyle(warm: warmDetail))
            .accessibilityIdentifier("settings.plugins.open.\(listing.id)")
            trailingControl
                .padding(.trailing, Space.lg)
        }
        .panelRow()
    }

    /// Warm the overview on press-in (d131b54230), so the request starts before the listing page
    /// pushes. The catalog de-duplicates, so a press followed by the page's own `loadDetail`
    /// sends one `plugin.registry.get`.
    private func warmDetail() {
        Task { await session.pluginCatalog.loadDetail(id: listing.id) }
    }

    @ViewBuilder private var trailingControl: some View {
        if let installed {
            Button(role: .destructive) {
                confirmsUninstall = true
            } label: {
                Text("Uninstall")
            }
            .buttonStyle(.paseoSecondary)
            .disabled(install.isRemoving(installed.id))
            .accessibilityLabel("Uninstall \(installed.displayName)")
            .confirmationDialog(
                "Remove \(installed.displayName)?",
                isPresented: $confirmsUninstall,
                titleVisibility: .visible
            ) {
                Button("Remove", role: .destructive) {
                    Task { await remove(installed) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    installed.installation == nil
                        ? "This plugin is a local folder; removing it keeps the folder on the host."
                        : "This deletes the plugin's downloaded copy from the host."
                )
            }
        } else {
            Button {
                confirmsInstall = true
            } label: {
                Text(installLabel)
            }
            .buttonStyle(.paseoSecondary)
            .disabled(operation?.isRunning == true)
            .accessibilityLabel("Install \(text.name)")
            .confirmationDialog(
                "Install \(text.name)?",
                isPresented: $confirmsInstall,
                titleVisibility: .visible
            ) {
                Button("Install") {
                    Task { await installFromListing() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(
                    pluginsOff
                        ? "From \(PluginDirectory.author(listing)) · \(PluginDirectory.source(listing)). Plugins are off on this host, so the plugin won't run until plugins are turned on. Plugins run unsandboxed."
                        : "From \(PluginDirectory.author(listing)) · \(PluginDirectory.source(listing)). Plugins run unsandboxed on the host."
                )
            }
        }
    }

    private func installFromListing() async {
        let plugin = await install.install(source: listing.id, subject: listing.id)
        if let plugin {
            toast?.show("Installed \(plugin.displayName)")
        }
    }

    private func remove(_ plugin: PluginListItem) async {
        if await install.remove(plugin.id) {
            toast?.show("Removed \(plugin.displayName)")
        } else {
            toast?.show(install.actionError ?? "Couldn't remove the plugin.")
        }
    }
}

// MARK: - Installed

/// One installed plugin: its name, where it came from and its state, with update and uninstall.
/// A plugin installed from a source has no listing page, so this row is its management surface.
private struct PluginInstalledRow: View {
    let plugin: PluginListItem
    let operation: PluginInstallStore.Operation?
    let isRemoving: Bool
    let isToggling: Bool
    /// Why this row's last switch failed. Shown under the name so the error stays at the action
    /// point even when the row is far down a long installed list.
    let toggleError: String?
    let updatePreview: PluginUpdatePreview?
    let onToggle: (Bool) -> Void
    let onUpdate: (PluginUpdatePreview) -> Void
    let onRemove: () -> Void

    private var meta: String {
        if let installation = plugin.installation {
            return PluginSources.formatInstallation(installation)
        }
        return plugin.path
    }

    private var updateRunning: Bool {
        operation?.kind == .update && operation?.isRunning == true
    }

    private var updateFailed: Bool {
        guard operation?.kind == .update, let status = operation?.status,
            case .failed = status
        else { return false }
        return true
    }

    private var updateFailure: String? {
        if let status = operation?.status, case .failed(let message) = status { return message }
        return nil
    }

    var body: some View {
        HStack(spacing: Space.md) {
            NavigationLink(value: SettingsRoute.plugin(plugin.id)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(plugin.displayName)
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text(meta)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.tertiaryInk)
                        .lineLimit(1)
                    if let error = plugin.error ?? toggleError ?? updateFailure {
                        Text(error)
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.failureInk)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("settings.plugins.open.\(plugin.id)")
            PluginEnabledSwitch(
                plugin: plugin,
                isToggling: isToggling,
                isLocked: isRemoving,
                onToggle: onToggle
            )
            if let updatePreview {
                Button(updateRunning ? "Updating…" : (updateFailed ? "Retry update" : "Update")) {
                    onUpdate(updatePreview)
                }
                .buttonStyle(.paseoSecondary)
                .disabled(updateRunning || isToggling)
                .accessibilityLabel("Update \(plugin.displayName)")
            }
            Menu {
                Button("Uninstall", role: .destructive, action: onRemove)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.glyph(.regular))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: Metrics.hitSize, height: Metrics.hitSize)
                    .contentShape(.rect)
            }
            .disabled(isRemoving || isToggling)
            .accessibilityLabel("More actions for \(plugin.displayName)")
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.sm)
        .panelRow()
    }
}

// MARK: - Install from source

/// The sheet that installs from a typed source: a registry ID, npm, GitHub, Git, or a local
/// folder. Installs stay open until they finish so a failure stays editable; the confirmation
/// says the plugin runs unsandboxed on the host and, when plugins are off, that the plugin will
/// not run until they are turned on.
private struct PluginSourceInstallSheet: View {
    let session: HostSession

    @Environment(\.dismiss) private var dismiss
    @Environment(\.toast) private var toast
    @State private var source = ""

    private static let subject = "source"

    private var install: PluginInstallStore { session.pluginInstall }
    private var operation: PluginInstallStore.Operation? { install.operation(for: Self.subject) }
    private var running: Bool { operation?.isRunning == true }
    private var trimmed: String { source.trimmingCharacters(in: .whitespacesAndNewlines) }
    /// Only claim plugins are off once the host config says so; an unloaded config is unknown.
    private var pluginsOff: Bool { install.pluginsAreKnown && !install.pluginsAreOn }
    private var failure: String? {
        if let status = operation?.status, case .failed(let message) = status { return message }
        return nil
    }

    var body: some View {
        SheetScaffold(
            "Install plugin",
            confirm: SheetConfirm(
                "Install", isEnabled: !trimmed.isEmpty, isWorking: running,
                identifier: "plugin.install.confirm"
            ) { confirm() }
        ) {
            List {
                Section {
                    TextField(
                        "owner/plugin, npm:…, github:…, git:…, or a folder", text: $source
                    )
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .disabled(running)
                    .accessibilityLabel("Plugin source")
                } footer: {
                    Text(
                        "A registry ID like owner/plugin, an npm package, a GitHub or Git source, or a local folder path."
                    )
                }
                if let failure {
                    Section {
                        InlineBanner(.failure, title: "Couldn't install", message: failure)
                    }
                }
                if pluginsOff {
                    Section {
                        InlineBanner(
                            .warning, title: "Plugins are off",
                            message:
                                "This host has plugins off, so the plugin won't run until plugins are turned on. Plugins run unsandboxed."
                        )
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Palette.background)
        }
        .interactiveDismissDisabled(running)
        // A failed source install leaves its run on the sheet's subject so the text stays
        // editable while it is open; closing the sheet forgets it, as upstream does.
        .onDisappear {
            if !running { install.dismissFailedOperation(Self.subject) }
        }
    }

    private func confirm() {
        let value = trimmed
        guard !value.isEmpty else { return }
        Task { await runInstall(value) }
    }

    private func runInstall(_ value: String) async {
        let plugin = await install.install(source: value, subject: Self.subject)
        if let plugin {
            toast?.show("Installed \(plugin.displayName)")
            install.dismissFailedOperation(Self.subject)
            dismiss()
        }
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
