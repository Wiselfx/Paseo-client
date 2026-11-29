import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// Installs, updates and uninstalls plugins on one host, and keeps the host's plugin list in
/// step with them. Source: `packages/app/src/plugins/gallery/operations.ts` and `actions.ts`,
/// with the list itself from `plugins/plugin-list.ts` and the wire from
/// `packages/protocol/src/messages.ts`.
///
/// A run outlives the screen that started it: leaving Plugins and coming back mid-install still
/// shows the run on its row. A finished run leaves no entry; the refreshed list says what
/// changed. Only one install or update runs per subject (a listing ID, a source, or a plugin ID),
/// so a double tap does not start the work twice.
@MainActor @Observable
public final class PluginInstallStore {
    public enum Phase: Sendable, Equatable {
        case idle
        case loading
        case ready
        case failed(String)
        /// The host predates `features.pluginManagement`; it cannot list or manage plugins.
        case unsupported
    }

    public enum OperationKind: Sendable, Equatable {
        case install
        case update
    }

    public struct Operation: Sendable, Equatable {
        public enum Status: Sendable, Equatable {
            case running
            case failed(String)
        }

        public var kind: OperationKind
        public var status: Status

        public init(kind: OperationKind, status: Status) {
            self.kind = kind
            self.status = status
        }

        public var isRunning: Bool { status == .running }
    }

    public private(set) var phase: Phase = .idle
    /// Configured plugins, ID ascending, as the host last reported them.
    public private(set) var plugins: [PluginListItem] = []
    /// The last list failure, kept so a stale list can show why it did not refresh.
    public private(set) var error: String?
    /// The last install/remove failure that has no row to show it on.
    public private(set) var actionError: String?
    /// Runs by subject: a listing ID or typed source for an install, a plugin ID for an update.
    public private(set) var operations: [String: Operation] = [:]
    /// Plugin IDs currently being removed.
    public private(set) var removingPluginIDs: Set<String> = []
    /// Plugin IDs with an enable or disable running. A second toggle on the same row is ignored.
    public private(set) var togglingPluginIDs: Set<String> = []
    /// The last failed enable or disable per plugin ID, so the row can show why its switch sprang
    /// back. Cleared by the next successful toggle of that plugin.
    public private(set) var toggleErrors: [String: String] = [:]
    /// The last failure turning plugins on or off for the whole host.
    public private(set) var pluginsEnabledError: String?
    /// A global plugin switch write is in flight.
    public private(set) var isSavingPluginsEnabled = false
    /// The reviewed update previews, including outcomes that are not an update.
    public private(set) var previews: [PluginUpdatePreview] = []
    public private(set) var updatesError: String?

    public private(set) var isSupported = false
    public private(set) var supportsSourceInstall = false
    public private(set) var supportsSourceUpdates = false

    /// Upstream's list is cheap and another client or the CLI can change it, so a mounted screen
    /// refetches after this long (`pluginListQueryKey` staleTimeMs).
    public static let staleness: TimeInterval = 1

    private let client: any DaemonClient
    private let hostSettings: HostSettingsStore
    private var lastLoadedAt: Date?
    private var updatesLoadedAt: Date?
    private var isLoadingUpdates = false
    /// Serializes catalog-driven reads; see `refreshCatalog()`.
    private var catalogRefreshRunning = false
    private var catalogRefreshAgain = false

    /// Upstream's update check shares the directory's ten-minute freshness.
    public static let updatesStaleness: TimeInterval = 10 * 60

    public init(client: any DaemonClient, hostSettings: HostSettingsStore) {
        self.client = client
        self.hostSettings = hostSettings
    }

    /// Whether the daemon would run this plugin. Plugins are off unless the user turned them on.
    public var pluginsAreOn: Bool { hostSettings.config?.pluginsEnabled == true }

    /// Reads the three capability gates once per `server_info`.
    public func update(serverInfo info: ServerInfo?) {
        guard let info else { return }
        isSupported = info.hasFeature("pluginManagement")
        supportsSourceInstall = info.hasFeature("pluginSourceInstallation")
        supportsSourceUpdates = info.hasFeature("pluginSourceUpdates")
        if !supportsSourceUpdates {
            previews = []
            updatesError = nil
        }
        if !isSupported {
            phase = .unsupported
        } else if case .unsupported = phase {
            phase = plugins.isEmpty ? .idle : .ready
        }
    }

    // MARK: - List

    public func plugin(id: String) -> PluginListItem? {
        plugins.first { $0.id == id }
    }

    /// The installed plugin a registry listing installed, when there is one.
    public func plugin(forListing listingID: String) -> PluginListItem? {
        plugins.installedByListing()[listingID]
    }

    public func operation(for subject: String) -> Operation? {
        operations[subject]
    }

    public func isRemoving(_ pluginID: String) -> Bool {
        removingPluginIDs.contains(pluginID)
    }

    /// Forgets a failed run once its error has been read. A running one keeps going.
    public func dismissFailedOperation(_ subject: String) {
        guard let status = operations[subject]?.status else { return }
        if case .failed = status { operations[subject] = nil }
    }

    public func clearActionError() {
        actionError = nil
    }

    public func loadIfNeeded() async {
        guard isSupported else { return }
        if lastLoadedAt != nil, let lastLoadedAt,
            Date().timeIntervalSince(lastLoadedAt) < Self.staleness
        {
            return
        }
        await load()
    }

    @discardableResult
    public func load(force: Bool = false) async -> Bool {
        guard isSupported else {
            phase = .unsupported
            return false
        }
        if phase == .loading, !force { return false }
        if !force, lastLoadedAt != nil, let lastLoadedAt,
            Date().timeIntervalSince(lastLoadedAt) < Self.staleness
        {
            phase = .ready
            return true
        }

        phase = .loading
        if plugins.isEmpty { error = nil }
        do {
            let response = try await client.send(PluginListRequest())
            plugins = response.plugins.sorted { $0.id < $1.id }
            lastLoadedAt = Date()
            error = nil
            phase = .ready
            return true
        } catch {
            let message = Self.errorText(error)
            self.error = message
            // A stale list wins over a failed refresh; only an empty list fails outright.
            phase = plugins.isEmpty ? .failed(message) : .ready
            return false
        }
    }

    // MARK: - Install and uninstall

    /// `plugin.source.install`. `subject` is where the run shows (a listing ID, or the typed
    /// source); `enablePlugins` is true only when the confirmation told the user installing
    /// turns plugins on. Returns the installed row, or nil when the run failed.
    @discardableResult
    public func install(
        source: String, id: String? = nil, ref: String? = nil, subject: String,
        enablePlugins: Bool, onInstalled: ((PluginListItem) -> Void)? = nil
    ) async -> PluginListItem? {
        let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if operations[subject]?.isRunning == true { return nil }
        operations[subject] = Operation(kind: .install, status: .running)
        do {
            if enablePlugins, !pluginsAreOn {
                var patch = DaemonConfigPatch()
                patch.pluginsEnabled = true
                guard await hostSettings.save(patch) else {
                    throw InstallFailure(
                        hostSettings.error ?? "Couldn't turn plugins on for this host.")
                }
            }
            let request = PluginSourceInstallRequest(
                source: trimmed, id: id, ref: ref)
            let response = try await client.send(request, timeout: .seconds(300))
            // Write the row before clearing the run, so the row goes straight to Installed.
            upsert(response.plugin)
            operations[subject] = nil
            actionError = nil
            onInstalled?(response.plugin)
            return response.plugin
        } catch {
            operations[subject] = Operation(
                kind: .install, status: .failed(Self.errorText(error)))
            return nil
        }
    }

    /// `plugin.directory.install`: install a local folder. The source install path already
    /// accepts a folder (`PluginSources.parseReference`), so this exists for a caller that
    /// already knows the path.
    @discardableResult
    public func installDirectory(
        path: String, id: String? = nil, enablePlugins: Bool
    ) async -> PluginListItem? {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if operations[trimmed]?.isRunning == true { return nil }
        operations[trimmed] = Operation(kind: .install, status: .running)
        do {
            if enablePlugins, !pluginsAreOn {
                var patch = DaemonConfigPatch()
                patch.pluginsEnabled = true
                guard await hostSettings.save(patch) else {
                    throw InstallFailure(
                        hostSettings.error ?? "Couldn't turn plugins on for this host.")
                }
            }
            let response = try await client.send(
                PluginDirectoryInstallRequest(path: trimmed, id: id))
            upsert(response.plugin)
            operations[trimmed] = nil
            actionError = nil
            return response.plugin
        } catch {
            operations[trimmed] = Operation(
                kind: .install, status: .failed(Self.errorText(error)))
            return nil
        }
    }

    /// `plugin.remove`. A managed plugin's download is deleted; a local folder is left on disk.
    @discardableResult
    public func remove(_ pluginID: String) async -> Bool {
        guard !removingPluginIDs.contains(pluginID) else { return false }
        removingPluginIDs.insert(pluginID)
        defer { removingPluginIDs.remove(pluginID) }
        do {
            _ = try await client.send(PluginRemoveRequest(pluginId: pluginID))
            plugins.removeAll { $0.id == pluginID }
            // A failed update or toggle belonged to this installation, not a later one with the
            // same ID.
            operations[pluginID] = nil
            previews.removeAll { $0.id == pluginID }
            toggleErrors[pluginID] = nil
            actionError = nil
            return true
        } catch {
            actionError = Self.errorText(error)
            return false
        }
    }

    // MARK: - Enable switches

    public func isToggling(_ pluginID: String) -> Bool {
        togglingPluginIDs.contains(pluginID)
    }

    /// Why this plugin's last enable or disable failed, shown beside its switch (upstream toasts
    /// the daemon's sentence at the action point).
    public func toggleError(for pluginID: String) -> String? {
        toggleErrors[pluginID]
    }

    public func clearPluginsEnabledError() {
        pluginsEnabledError = nil
    }

    /// `plugin.enable` / `plugin.disable`: turns one configured plugin on or off. The daemon
    /// answers the row as it now sees it, which replaces the list entry so every screen agrees.
    /// Upstream shows no toast here: the switch already shows the result.
    @discardableResult
    public func setEnabled(_ enabled: Bool, pluginID: String) async -> Bool {
        guard !togglingPluginIDs.contains(pluginID) else { return false }
        togglingPluginIDs.insert(pluginID)
        toggleErrors[pluginID] = nil
        defer { togglingPluginIDs.remove(pluginID) }
        do {
            let plugin: PluginListItem
            if enabled {
                plugin = try await client.send(PluginEnableRequest(pluginId: pluginID)).plugin
            } else {
                plugin = try await client.send(PluginDisableRequest(pluginId: pluginID)).plugin
            }
            upsert(plugin)
            toggleErrors[pluginID] = nil
            return true
        } catch {
            // The row keeps `plugin.error` for what the daemon reports about the plugin itself,
            // so this failure lives beside the switch instead of in the shared install banner.
            toggleErrors[pluginID] = Self.errorText(error)
            return false
        }
    }

    /// A pushed `status` this store owns. `plugin_catalog_changed` fires for every plugin the
    /// daemon starts, stops, installs, removes or fails, including changes from another client or
    /// the CLI; the list refetches so every row shows the daemon's answer. Upstream keeps the same
    /// feed (`gallery/queries.ts` and the pre-gallery `plugins-page.tsx`).
    internal func handle(messageType: String, raw: Data) {
        guard messageType == "status", isSupported,
            let changed = try? JSONDecoder().decode(
                SessionPayloadEnvelope<PluginCatalogChanged>.self, from: raw
            ).payload,
            changed.status == "plugin_catalog_changed"
        else { return }
        Task { await refreshCatalog() }
    }

    /// The host-wide plugin switch (`set_daemon_config_request` with `pluginsEnabled`). Plugins
    /// are off unless the user turns them on here; this never enables them on its own.
    @discardableResult
    public func setPluginsEnabled(_ enabled: Bool) async -> Bool {
        guard !isSavingPluginsEnabled else { return false }
        isSavingPluginsEnabled = true
        defer { isSavingPluginsEnabled = false }
        var patch = DaemonConfigPatch()
        patch.pluginsEnabled = enabled
        let saved = await hostSettings.save(patch)
        if saved {
            pluginsEnabledError = nil
            // The switch gates every row, so the rows must pick up what the daemon did to them.
            // Upstream's mutation refreshes the list on success; the daemon starts and stops
            // plugins asynchronously, so the catalog feed corrects any state this read misses.
            await refreshCatalog()
        } else {
            pluginsEnabledError = hostSettings.error ?? "Couldn't change the plugin switch."
        }
        return saved
    }

    /// Refetches the list for a catalog change, serialized so a burst of `plugin_catalog_changed`
    /// events (one per plugin while the daemon starts or stops them) collapses into one read at a
    /// time instead of overlapping. A change that arrives mid-read sets `catalogRefreshAgain` and
    /// gets a second read once the current one finishes, so the final state is never dropped.
    private func refreshCatalog() async {
        if catalogRefreshRunning {
            catalogRefreshAgain = true
            return
        }
        catalogRefreshRunning = true
        defer { catalogRefreshRunning = false }
        repeat {
            catalogRefreshAgain = false
            _ = await load(force: true)
        } while catalogRefreshAgain
    }

    // MARK: - Updates

    /// The preview that offers an update for a plugin, if there is one.
    public func updatePreview(for pluginID: String) -> PluginUpdatePreview? {
        previews.first { $0.id == pluginID && $0.outcome == .update }
    }

    public var pendingUpdates: [PluginUpdatePreview] {
        previews.filter { $0.outcome == .update }
    }

    /// `plugin.source.update.preview`. Gated by `features.pluginSourceUpdates`.
    @discardableResult
    public func loadUpdates(
        pluginId: String? = nil, target: PluginUpdateSelection? = nil
    ) async -> Bool {
        guard supportsSourceUpdates else {
            previews = []
            updatesError = nil
            return false
        }
        do {
            let response = try await client.send(
                PluginSourceUpdatePreviewRequest(pluginId: pluginId, target: target),
                timeout: .seconds(300))
            previews = response.plugins
            updatesLoadedAt = Date()
            updatesError = nil
            return true
        } catch {
            updatesError = Self.errorText(error)
            return false
        }
    }

    /// Checks for updates when the cached check is missing or stale.
    public func loadUpdatesIfNeeded() async {
        guard supportsSourceUpdates, !isLoadingUpdates else { return }
        if let updatesLoadedAt,
            Date().timeIntervalSince(updatesLoadedAt) < Self.updatesStaleness
        {
            return
        }
        isLoadingUpdates = true
        await loadUpdates()
        isLoadingUpdates = false
    }

    /// `plugin.source.update.apply`. A result that fails stays on its row so the user can retry;
    /// a failed apply rechecks updates because the proposal no longer matches what was reviewed.
    public func applyUpdates(
        _ proposals: [PluginUpdateProposal],
        onUpdated: (([PluginListItem]) -> Void)? = nil
    ) async {
        let active = proposals.filter { operations[$0.id]?.isRunning != true }
        guard !active.isEmpty else { return }
        for proposal in active {
            operations[proposal.id] = Operation(kind: .update, status: .running)
        }
        do {
            let response = try await client.send(
                PluginSourceUpdateApplyRequest(proposals: active), timeout: .seconds(300))
            var updated: [PluginListItem] = []
            for result in response.plugins {
                if result.outcome == .updated, let plugin = result.plugin {
                    upsert(plugin)
                    updated.append(plugin)
                    operations[result.id] = nil
                } else {
                    operations[result.id] = Operation(
                        kind: .update,
                        status: .failed(result.error ?? "Update failed"))
                }
            }
            let updatedIDs = Set(updated.map(\.id))
            previews.removeAll { updatedIDs.contains($0.id) }
            if !updated.isEmpty { onUpdated?(updated) }
            if updated.count < response.plugins.count { await loadUpdates() }
        } catch {
            for proposal in active {
                operations[proposal.id] = Operation(
                    kind: .update, status: .failed(Self.errorText(error)))
            }
            await loadUpdates()
        }
    }

    // MARK: - Helpers

    private func upsert(_ plugin: PluginListItem) {
        if let index = plugins.firstIndex(where: { $0.id == plugin.id }) {
            plugins[index] = plugin
        } else {
            plugins.append(plugin)
        }
        plugins.sort { $0.id < $1.id }
    }

    /// A local failure that has to read like the daemon's own sentence.
    private struct InstallFailure: LocalizedError {
        let message: String
        init(_ message: String) { self.message = message }
        var errorDescription: String? { message }
    }

    static func errorText(_ error: Error) -> String {
        if let localized = error as? LocalizedError, let message = localized.errorDescription {
            return message
        }
        return error.localizedDescription
    }
}
