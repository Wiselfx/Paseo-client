import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// Host-scoped settings and presence for one daemon: the mutable config document, provider enable
/// switches, agent profiles, slash commands, push-token registration and the 15 s heartbeat.
///
/// Owned by `HostSession`. Configuration writes are surgical patches: only the fields the caller
/// sets go out, so unknown daemon config survives untouched.
///
/// IMPLEMENTATION TICKET: docs/tickets/PHASE3-BACKEND.md (T10)
@MainActor @Observable
public final class HostSettingsStore {
    public enum Phase: Sendable, Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    public private(set) var phase: Phase = .idle
    /// The last successful read or patch response. Nil until `load()` succeeds.
    public private(set) var config: DaemonConfig?
    /// Last failed load, patch, command or push action. Cleared by the next success.
    public private(set) var error: String?
    public private(set) var isSaving = false
    /// Slash commands by agent id, as last loaded.
    public private(set) var commandsByAgent: [String: [AgentSlashCommand]] = [:]
    /// Last command-listing error per agent id.
    public private(set) var commandErrorsByAgent: [String: String] = [:]

    // Capability flags, read once per `server_info`.
    /// `features.agentProfiles`: old daemons silently drop the key when saving config.
    public private(set) var supportsProfiles = false
    /// `features.providerShownModels` (daemon v0.18.1): the daemon accepts and overlays
    /// `shownModels`, so the curation checkboxes are meaningful. Upstream gates on the same
    /// feature (`COMPAT(providerShownModels)`).
    public private(set) var supportsShownModels = false
    /// `features.pushTokenRevocation`: only capable daemons accept `push.unregister.request`.
    public private(set) var supportsPushTokenRevocation = false
    /// `features.pushNotificationPreferences`: only capable daemons keep per-device preferences
    /// with the push token (COMPAT, daemon v0.18.0). Older hosts get a token-only registration,
    /// which they still filter with their legacy rules.
    public private(set) var supportsPushNotificationPreferences = false
    /// `features.daemonDiagnostics`: only capable daemons answer `diagnostics.request`.
    public private(set) var supportsDaemonDiagnostics = false
    /// `features.daemonStatusRpc`: only capable daemons answer `daemon.get_pairing_offer`.
    public private(set) var supportsPairingOffer = false
    /// `features.relayConfig`: only capable daemons accept relay config patches.
    public private(set) var supportsRelayConfig = false
    /// `features.providerRemoval`: only capable daemons may delete a provider entry from config.
    /// Without it the detail page hides Remove rather than send a patch the host would ignore.
    public private(set) var supportsProviderRemoval = false
    /// `features.providerInstallation`: only capable daemons answer the inspect, update-check and
    /// update RPCs. Without it the detail page shows no Installation section at all.
    public private(set) var supportsProviderInstallation = false
    /// `features.idleRuntimeCleanupSetting`: the host reports `idleRuntimeCleanup` and accepts the
    /// patch (COMPAT, daemon v0.13.0). Older hosts hide the card.
    public private(set) var supportsIdleRuntimeCleanup = false
    /// `features.resumeOnStartupSetting`: same for `resumeOnStartup`/`resumePrompt` (v0.14.0).
    public private(set) var supportsResumeOnStartup = false
    /// `features.daemonToolsConfig` (daemon v0.18.2): the host understands `daemon.tools` and its
    /// tool groups. Absent hosts keep the legacy `mcp.injectIntoAgents` / `browserTools.enabled`
    /// switches (upstream 95cc11ab7b).
    public private(set) var supportsDaemonToolsConfig = false
    /// `features.metadataGenerationInstructions`: only capable daemons keep a host-wide
    /// instructions field. An older daemon drops it on patch, so the editor stays hidden
    /// rather than showing a no-op (COMPAT, daemon v0.18.0).
    public private(set) var supportsMetadataInstructions = false
    /// `features.daemonConfigReload`: only capable daemons answer `daemon.config.reload.request`,
    /// the RPC that reports which saved changes still need a restart.
    public private(set) var supportsConfigReload = false
    /// `features.terminalsSurviveRestart`: restart keeps terminals, so the close-terminals option
    /// only makes sense when it is advertised. Upstream gates the same row on it
    /// (`packages/app/src/screens/settings/host-page.tsx:568-571`).
    public private(set) var terminalsSurviveRestart = false
    /// `features.daemonSelfUpdate`: only capable daemons accept `daemon.update.request`.
    public private(set) var supportsSelfUpdate = false
    /// `features.daemonStatusRpc`: the update flow reads `daemon.get_status` to prove the
    /// replacement worker's version.
    public private(set) var supportsDaemonStatus = false
    /// A Desktop-bundled daemon: it reports self-update but only Paseo Desktop may run it.
    public private(set) var desktopManaged = false

    // Presence state. The app drives this from focus and visibility changes.
    public private(set) var isPresenting = false
    public private(set) var focusedAgentId: String?
    /// The terminal the user is looking at. Never set together with `focusedAgentId`.
    public private(set) var focusedTerminalId: String?
    /// The agent that held focus when a terminal took it, restored when the terminal goes away.
    /// Upstream keeps one focus pair from the focused pane's active tab and recomputes both on
    /// every tab change (`packages/app/src/screens/workspace/workspace-screen.tsx:1500-1526`);
    /// restoring the agent when the panel's terminal page closes gives the daemon the same end
    /// state. `focusAgent` keeps it current, so a chat closed or switched while the panel was open
    /// is never resurrected.
    private var agentBeforeTerminal: String?
    public private(set) var appVisible = true
    public private(set) var lastPresenceSentAt: Date?
    /// Number of heartbeats written to the socket, including the immediate ones on changes.
    public private(set) var presenceSentCount = 0

    private let client: any DaemonClient
    private let heartbeatInterval: Duration
    private var deviceType: PresenceDeviceType = .mobile
    private var appVisibilityChangedAt: String?
    private var presenceTask: Task<Void, Never>?
    /// Last `providers_snapshot_update` entries seen, by provider id. The first update only
    /// seeds this baseline (upstream ignores initial discovery); later updates are diffed
    /// against it to decide whether slash commands must be refetched.
    private var providerSnapshotBaseline: [String: ProviderSnapshotEntry]?
    /// True once `serverInfoChanged` has run. A later call means the daemon reconnected
    /// (`HostSession` reports every `.connected`), so cached commands are dropped.
    private var hasSeenServerInfo = false

    /// - Parameter heartbeatInterval: 15 s in the app; tests pass a short interval.
    public init(client: any DaemonClient, heartbeatInterval: Duration = .seconds(15)) {
        self.client = client
        self.heartbeatInterval = heartbeatInterval
    }

    // MARK: Config

    /// Reads the daemon config. Safe to call again (pull to refresh, or after a reconnect).
    public func load() async {
        phase = .loading
        do {
            let response = try await client.send(GetDaemonConfigRequest())
            config = response.config
            error = nil
            phase = .ready
        } catch {
            let message = hostSettingsErrorText(error)
            self.error = message
            phase = .failed(message)
        }
    }

    /// Applies one surgical patch and stores the daemon's effective config. Returns false with
    /// `error` set when the daemon rejects it or the socket fails.
    ///
    /// `set_daemon_config_request` has no revision field: `expectedRevision` belongs to the
    /// project-config RPC (`write_project_config_request`), not to daemon config. The daemon's
    /// response is the effective config after the merge, which is what this store adopts.
    ///
    /// The set response carries no restart information, so on a daemon that advertises
    /// `features.daemonConfigReload` the save is followed by a reload: a saved-but-inactive
    /// setting must not look applied (`public-docs/configuration.md:59`).
    @discardableResult
    public func save(_ patch: DaemonConfigPatch) async -> Bool {
        isSaving = true
        defer { isSaving = false }
        do {
            let response = try await client.send(SetDaemonConfigRequest(config: patch))
            config = response.config
            error = nil
            phase = .ready
            await refreshRestartRequirements()
            return true
        } catch {
            self.error = hostSettingsErrorText(error)
            return false
        }
    }

    /// Paths the last save reported as needing a daemon restart, oldest save last. Empty when the
    /// daemon applied everything, when it cannot answer `daemon.config.reload.request`, or after
    /// the next successful restart.
    public private(set) var restartRequiredPaths: [String] = []

    /// Asks the daemon what it applied and what still needs a restart. Upstream:
    /// `public-docs/configuration.md:59` and the wire response at `packages/protocol/src/messages.ts:5552-5561`.
    /// A failure here is silent on purpose: the save succeeded, and a missing restart hint must
    /// never read as a failed save.
    private func refreshRestartRequirements() async {
        guard supportsConfigReload else {
            restartRequiredPaths = []
            return
        }
        do {
            let response = try await client.send(ReloadDaemonConfigRequest())
            restartRequiredPaths = response.restartRequiredPaths
        } catch {
            restartRequiredPaths = []
        }
    }

    /// Provider rows in the daemon's config, in provider-id order.
    public var providerSettings: [(provider: String, settings: DaemonProviderConfig)] {
        (config?.providers ?? [:]).sorted { $0.key < $1.key }.map { (provider: $0.key, settings: $0.value) }
    }

    /// The user's custom models for one provider, from `config.providers[id].additionalModels`.
    public func additionalModels(for provider: String) -> [DaemonProviderModel] {
        config?.providers[provider]?.additionalModels ?? []
    }

    /// Tail of the serialized custom-model write queue. `additionalModels` is a whole-array
    /// per-provider patch, and `config` only adopts the daemon's answer after the round trip, so
    /// two quick edits that both read the list at tap time would drop the first one. Same pattern
    /// as `profileWriteTail`.
    private var additionalModelsWriteTail: Task<Bool, Never>?

    /// Applies `update` to the provider's latest custom-model list and writes the result.
    /// Mutations on one host are serialized, and each computes its change against the list the
    /// previous write adopted, so overlapping edits compose instead of clobbering each other.
    /// Refuses to write before the config has loaded: an unknown list looks empty, and writing it
    /// back would delete the models the host holds. Returns false with `error` set on failure.
    @discardableResult
    public func mutateAdditionalModels(
        provider: String,
        _ update: @escaping @MainActor (inout [DaemonProviderModel]) -> Void
    ) async -> Bool {
        guard config != nil else {
            error = "The host configuration is not loaded yet."
            return false
        }
        let previous = additionalModelsWriteTail
        let write = Task { @MainActor () -> Bool in
            _ = await previous?.value
            var next = additionalModels(for: provider)
            update(&next)
            var patch = DaemonConfigPatch()
            patch.providers = [provider: DaemonConfigPatch.Provider(additionalModels: next)]
            return await save(patch)
        }
        additionalModelsWriteTail = write
        return await write.value
    }

    /// The model ids the user picked to list first in pickers, from
    /// `config.providers[id].shownModels`. Empty means every model shows.
    public func shownModels(for provider: String) -> [String] {
        config?.providers[provider]?.shownModels ?? []
    }

    /// The result of the last `providerDiagnostic(_:)` call for a provider, keyed by provider id.
    public private(set) var providerDiagnostics: [String: ProviderDiagnosticState] = [:]

    /// What one provider's diagnostic did most recently. Observable; the UI reads it.
    public enum ProviderDiagnosticState: Sendable, Equatable {
        case loading
        /// The daemon's probe output; shown mono in the provider sheet.
        case ready(String)
        /// The probe failed; the message is shown in place of the log.
        case failed(String)
    }

    // MARK: Provider installation

    /// The last installation read for a provider. `unsupported` means the daemon does not
    /// advertise `features.providerInstallation`; the section stays hidden.
    public enum ProviderInstallationPhase: Sendable, Equatable {
        case unsupported
        case loading
        /// The provider's installation contract, or nil when it declares none.
        case ready(ProviderInstallation?)
        case failed(String)
    }

    /// The last update check for a provider. `hidden` until the provider reports itself installed,
    /// matching upstream: the check is a separate request that never delays the version.
    public enum ProviderUpdateCheckPhase: Sendable, Equatable {
        case hidden
        case loading
        case ready(ProviderInstallationUpdateCheck?)
        case failed(String)
    }

    /// The daemon-owned update the screen follows, plus the local start request's state.
    public struct ProviderUpdateState: Sendable, Equatable {
        public var current: ProviderInstallationUpdate?
        public var starting = false
        public var startError: String?

        public init() {}
    }

    public private(set) var providerInstallations: [String: ProviderInstallationPhase] = [:]
    public private(set) var providerUpdateChecks: [String: ProviderUpdateCheckPhase] = [:]
    public private(set) var providerUpdates: [String: ProviderUpdateState] = [:]
    /// Subscriptions this store opened for update progress, by provider.
    private var providerUpdateSubscriptionIds: [String: String] = [:]
    /// Providers whose detail page is open, so a reconnect can open their subscriptions again.
    private var observedProviderUpdates: Set<String> = []
    /// The update this screen saw running, by provider. A success arrives as live progress or as
    /// the snapshot a reconnect delivers; either way the host dropped its cached answers, so the
    /// version and update check are read again.
    private var providerUpdateRunningIds: [String: String] = [:]

    public func installationState(for provider: String) -> ProviderInstallationPhase {
        providerInstallations[provider] ?? .loading
    }

    public func updateCheckState(for provider: String) -> ProviderUpdateCheckPhase {
        providerUpdateChecks[provider] ?? .hidden
    }

    public func updateState(for provider: String) -> ProviderUpdateState {
        providerUpdates[provider] ?? ProviderUpdateState()
    }

    /// Reads a provider's installation. A refresh keeps the last answer on screen until the new
    /// one arrives, and a failed refresh replaces it with the failure (never the stale answer).
    public func loadProviderInstallation(_ provider: String, refresh: Bool = false) async {
        guard supportsProviderInstallation else {
            providerInstallations[provider] = .unsupported
            providerUpdateChecks[provider] = .hidden
            return
        }
        if providerInstallations[provider] == nil {
            providerInstallations[provider] = .loading
        }
        do {
            let response = try await client.send(
                ProviderInstallationInspectRequest(provider: provider, refresh: refresh))
            if let error = response.error {
                providerInstallations[provider] = .failed(error)
            } else {
                providerInstallations[provider] = .ready(response.installation)
            }
        } catch {
            providerInstallations[provider] = .failed(hostSettingsErrorText(error))
        }
    }

    /// Reads the provider's update check. It only runs once the provider reports itself installed:
    /// the version row never waits on it. A failed check is shown as inconclusive, never as
    /// up to date.
    public func checkProviderUpdates(_ provider: String, refresh: Bool = false) async {
        guard supportsProviderInstallation else {
            providerUpdateChecks[provider] = .hidden
            return
        }
        guard providerIsInstalled(provider) else {
            providerUpdateChecks[provider] = .hidden
            return
        }
        if providerUpdateChecks[provider] == nil
            || providerUpdateChecks[provider] == ProviderUpdateCheckPhase.hidden
        {
            providerUpdateChecks[provider] = .loading
        }
        do {
            let response = try await client.send(
                ProviderInstallationCheckUpdatesRequest(provider: provider, refresh: refresh))
            if let error = response.error {
                providerUpdateChecks[provider] = .failed(error)
            } else {
                providerUpdateChecks[provider] = .ready(response.updateCheck)
            }
        } catch {
            providerUpdateChecks[provider] = .failed(hostSettingsErrorText(error))
        }
    }

    /// Refresh on the provider page: read the installation, then the update check when the
    /// provider is installed. Both bypass the daemon's caches, so a manual refresh can clear a
    /// failed update and show what the provider reports now.
    public func refreshProviderInstallation(_ provider: String, refresh: Bool) async {
        await loadProviderInstallation(provider, refresh: refresh)
        if providerIsInstalled(provider) {
            await checkProviderUpdates(provider, refresh: refresh)
        } else {
            providerUpdateChecks[provider] = .hidden
        }
    }

    /// Starts the provider's own update, or joins the one already running. Progress arrives on
    /// the provider's subscription, not as this response.
    public func startProviderUpdate(_ provider: String) async {
        guard supportsProviderInstallation else { return }
        var state = providerUpdates[provider] ?? ProviderUpdateState()
        state.starting = true
        state.startError = nil
        providerUpdates[provider] = state
        do {
            let response = try await client.send(
                ProviderInstallationUpdateRequest(provider: provider))
            var next = providerUpdates[provider] ?? ProviderUpdateState()
            next.starting = false
            if let error = response.error {
                next.startError = error
            } else if let update = response.update,
                next.current?.operation.id != update.operation.id
            {
                // Progress for this operation may already have arrived; keep the further-along copy.
                next.current = update
            }
            providerUpdates[provider] = next
            // The subscription usually reports the running operation first; recording it here too
            // means a success is still noticed if that frame was missed.
            if let update = response.update {
                followProviderUpdate(update, provider: provider)
            }
        } catch {
            var next = providerUpdates[provider] ?? ProviderUpdateState()
            next.starting = false
            next.startError = hostSettingsErrorText(error)
            providerUpdates[provider] = next
        }
    }

    /// Follows one provider's update while its detail page is open. The subscription snapshot
    /// carries an update that started before this page appeared or survived a reconnect.
    public func observeProviderUpdate(_ provider: String) async {
        guard supportsProviderInstallation else { return }
        observedProviderUpdates.insert(provider)
        if let previous = providerUpdateSubscriptionIds.removeValue(forKey: provider) {
            await client.releaseOwnedSubscription(previous)
        }
        do {
            let response = try await client.send(
                ProviderInstallationUpdateSubscribeRequest(provider: provider))
            if let subscriptionId = response.subscriptionId {
                providerUpdateSubscriptionIds[provider] = subscriptionId
            }
            guard response.error == nil else { return }
            var state = providerUpdates[provider] ?? ProviderUpdateState()
            state.current = response.update
            providerUpdates[provider] = state
            if let update = response.update {
                followProviderUpdate(update, provider: provider)
            }
        } catch {
            // Advisory: the version and Update button still work without progress frames.
        }
    }

    /// Releases the provider's update subscription when its detail page goes away. The daemon
    /// keeps running the update; reopening reads its snapshot.
    public func stopObservingProviderUpdate(_ provider: String) async {
        observedProviderUpdates.remove(provider)
        providerUpdateRunningIds[provider] = nil
        if let subscriptionId = providerUpdateSubscriptionIds.removeValue(forKey: provider) {
            await client.releaseOwnedSubscription(subscriptionId)
        }
    }

    private func providerIsInstalled(_ provider: String) -> Bool {
        guard case .some(.ready(let installation)) = providerInstallations[provider],
            let inspection = installation?.inspection,
            case .installed = inspection
        else { return false }
        return true
    }

    /// Tracks the update this screen saw running. A success the screen saw running rereads the
    /// version and update check whether the settled operation arrived as progress or as a
    /// reconnect snapshot.
    private func followProviderUpdate(_ update: ProviderInstallationUpdate, provider: String) {
        let operation = update.operation
        if operation.isRunning {
            providerUpdateRunningIds[provider] = operation.id
            return
        }
        guard providerUpdateRunningIds[provider] == operation.id else { return }
        providerUpdateRunningIds[provider] = nil
        guard operation.isSucceeded else { return }
        Task {
            await refreshProviderInstallation(provider, refresh: true)
        }
    }

    /// A provider is enabled unless the config explicitly disables it.
    public func isProviderEnabled(_ providerId: String) -> Bool {
        config?.providers[providerId]?.enabled ?? true
    }

    /// Flips one provider's enable switch. This is a config patch: `providers` is a per-provider
    /// merge, not a replacement.
    @discardableResult
    public func setProviderEnabled(_ providerId: String, _ enabled: Bool) async -> Bool {
        var patch = DaemonConfigPatch()
        patch.providers = [providerId: DaemonConfigPatch.Provider(enabled: enabled)]
        return await save(patch)
    }

    /// Saved profiles. Empty unless the daemon advertises `features.agentProfiles`.
    public var profiles: [AgentProfile] {
        guard supportsProfiles else { return [] }
        return config?.agentProfiles ?? []
    }

    /// Tail of the serialized profile-write queue. Profile writes are whole-list patches and there
    /// is no per-profile RPC, so two mutations that both read `profiles` before either reply lands
    /// would overwrite each other (two quick moves, duplicate then move, a profile save racing a
    /// roster action). Upstream fixed the same race with a per-host queue:
    /// `packages/app/src/agent-profiles/internal/profile-write-queue.ts`.
    private var profileWriteTail: Task<Bool, Never>?

    /// Applies `update` to the latest profile list and writes the result. Mutations on one host
    /// are serialized, and each computes its change against the list the previous write adopted,
    /// so overlapping edits compose instead of clobbering each other. Returns false with `error`
    /// set when the daemon rejects the write or the host cannot store profiles.
    @discardableResult
    public func mutateProfiles(
        _ update: @escaping @MainActor (inout [AgentProfile]) -> Void
    ) async -> Bool {
        // Never compute a whole-list write from a list we have not read: an unknown list looks
        // empty, and writing [new] would delete the profiles the daemon holds. Upstream's queue
        // skips a mutation whose `readCurrent` returns null for the same reason.
        guard supportsProfiles, config != nil else {
            error = supportsProfiles
                ? "The host configuration is not loaded yet."
                : "This host cannot store agent profiles."
            return false
        }
        let previous = profileWriteTail
        let write = Task { @MainActor () -> Bool in
            _ = await previous?.value
            var next = profiles
            update(&next)
            return await saveProfiles(next)
        }
        profileWriteTail = write
        return await write.value
    }

    /// Persists the whole profile list; there is no per-profile RPC. Gated on the daemon's
    /// `features.agentProfiles`: returns false with `error` set when the daemon cannot store
    /// profiles (an old daemon would silently drop the key on save).
    ///
    /// Callers that mutate an existing list should use `mutateProfiles(_:)` instead, which
    /// serializes overlapping writes.
    @discardableResult
    public func saveProfiles(_ next: [AgentProfile]) async -> Bool {
        guard supportsProfiles else {
            error = "This host cannot store agent profiles."
            return false
        }
        var patch = DaemonConfigPatch()
        patch.agentProfiles = next
        return await save(patch)
    }

    /// Saved terminal launch commands. Until the user saves the list for the first time the
    /// shipped defaults stand in, exactly like upstream's
    /// `config.terminalProfiles ?? DEFAULT_TERMINAL_PROFILES` in settings. This is the persisted
    /// view, not the read-time adopted one (`TerminalProfiles.resolve`), so opening settings and
    /// reordering must not bake prompt adoption into the user's config.
    public var terminalProfiles: [TerminalProfile] {
        config?.terminalProfiles ?? TerminalProfiles.defaults
    }

    /// Persists the whole terminal profile list; there is no per-profile RPC. Upstream writes the
    /// whole list back through `patchConfig({ terminalProfiles: next })`.
    @discardableResult
    public func saveTerminalProfiles(_ next: [TerminalProfile]) async -> Bool {
        var patch = DaemonConfigPatch()
        patch.terminalProfiles = next
        return await save(patch)
    }

    /// Tail of the serialized terminal-profile write queue. The list is a whole-array config
    /// value, and `config` only adopts the daemon's answer after the round trip, so two quick
    /// moves that both read the list at tap time would drop the first one. Same pattern as
    /// `profileWriteTail`.
    private var terminalProfilesWriteTail: Task<Bool, Never>?

    /// Applies `update` to the latest terminal-profile list and writes the result. Overlapping
    /// edits compose instead of clobbering each other. Refuses to write before the config loads,
    /// because an unknown list reads as the shipped defaults. Returns false with `error` set on
    /// failure.
    @discardableResult
    public func mutateTerminalProfiles(
        _ update: @escaping @MainActor (inout [TerminalProfile]) -> Void
    ) async -> Bool {
        guard config != nil else {
            error = "The host configuration is not loaded yet."
            return false
        }
        let previous = terminalProfilesWriteTail
        let write = Task { @MainActor () -> Bool in
            _ = await previous?.value
            var next = terminalProfiles
            update(&next)
            return await saveTerminalProfiles(next)
        }
        terminalProfilesWriteTail = write
        return await write.value
    }

    /// Re-runs the daemon's probe for one provider and stores the result. Failures are stored as
    /// `.failed(message)`, never thrown; the daemon's probe can take a while, so this uses a
    /// longer timeout than ordinary requests.
    @discardableResult
    public func providerDiagnostic(_ provider: String) async -> Bool {
        providerDiagnostics[provider] = .loading
        do {
            let response = try await client.send(
                ProviderDiagnosticRequest(provider: provider), timeout: .seconds(120))
            providerDiagnostics[provider] = .ready(response.diagnostic)
            return true
        } catch {
            providerDiagnostics[provider] = .failed(hostSettingsErrorText(error))
            return false
        }
    }

    // MARK: Slash commands

    /// Loads the slash-command menu for one agent. With `draft` it asks for the commands a draft
    /// would have instead of the live agent's.
    ///
    /// A draft's caller passes its `draftId` as `agentId`, so the cache slot is shared by every
    /// config that draft tries. A failed draft load therefore returns no commands (the menu shows
    /// the error) rather than serving the previous config's list from that slot; upstream keys the
    /// draft query by config, so a new config has no data until it answers.
    ///
    /// Duplicate names are dropped first-wins before the menu sees them: an older daemon can emit
    /// a provider's built-in command and the same-named skill twice, and both composers key their
    /// rows by name. `COMPAT(dedupeListCommands)`: upstream added the same app-side guard in
    /// `agent-commands/use-query.ts` for daemons that predate the server-side dedupe.
    @discardableResult
    public func loadCommands(for agentId: String, draft: AgentDraftConfig? = nil) async -> [AgentSlashCommand] {
        do {
            let response = try await client.send(
                ListCommandsRequest(agentId: agentId, draftConfig: draft))
            if let error = response.error {
                commandErrorsByAgent[agentId] = error
                return draft == nil ? (commandsByAgent[agentId] ?? []) : []
            }
            commandErrorsByAgent[agentId] = nil
            var seen = Set<String>()
            let commands = response.commands.filter { seen.insert($0.name).inserted }
            commandsByAgent[agentId] = commands
            return commands
        } catch {
            commandErrorsByAgent[agentId] = hostSettingsErrorText(error)
            return draft == nil ? (commandsByAgent[agentId] ?? []) : []
        }
    }

    public func commands(for agentId: String) -> [AgentSlashCommand] {
        commandsByAgent[agentId] ?? []
    }

    public func commandError(for agentId: String) -> String? {
        commandErrorsByAgent[agentId]
    }

    /// Drops cached commands when a conversation closes.
    public func clearCommands(for agentId: String) {
        commandsByAgent[agentId] = nil
        commandErrorsByAgent[agentId] = nil
    }

    /// Drops every cached slash-command list, so the next `loadCommands` refetches.
    ///
    /// Upstream refetches an agent's commands via React Query invalidation
    /// (`agent-commands/cache/index.ts`, `data/push-router.ts`): on a
    /// `providers_snapshot_update` when that agent's provider entry changes in a relevant
    /// field (status, enabled, source, models, modes, defaultModeId), and on an explicit
    /// provider refresh (all catalogs). Session commands are keyed by agent id only, so a
    /// model/mode change on a live agent does not itself refetch; draft commands are keyed
    /// by provider/cwd/mode/model/thinking, so a new draft config asks again (`loadCommands(draft:)`
    /// refetches per config and never serves another config's list from the draft's slot).
    /// `daemon_config_changed`
    /// does not invalidate commands upstream. This store has no agent→provider map, so a
    /// relevant provider change drops all agents' lists — a superset of upstream's
    /// provider-scoped predicate, never a stale subset.
    public func invalidateCommands() {
        commandsByAgent = [:]
        commandErrorsByAgent = [:]
    }

    // MARK: Host diagnostics

    /// What the last `loadDiagnostics()` did. `.unsupported` is quiet: daemons without
    /// `features.daemonDiagnostics` never answer the request, so no request is sent and no
    /// error is recorded.
    public enum DiagnosticsState: Sendable, Equatable {
        case idle
        case unsupported
        case loading
        /// The daemon's diagnostic bundle, verbatim. The UI scrubs it before display/share.
        case ready(String)
        case failed(String)
    }

    public private(set) var diagnosticsState: DiagnosticsState = .idle

    /// What the last `loadPairingOffer()` did. The offer URL is a credential: it lives
    /// only here, transiently, until the Pair device page clears it on close. Never logged.
    public enum PairingOfferState: Sendable, Equatable {
        case idle
        case loading
        case received(url: String, relayEnabled: Bool)
        case failed(String)
    }

    public private(set) var pairingOfferState: PairingOfferState = .idle

    /// Fetches the daemon's pairing offer. Gated on `features.daemonStatusRpc`: returns false
    /// without sending anything when the daemon cannot serve it. No caching across calls.
    @discardableResult
    public func loadPairingOffer() async -> Bool {
        guard supportsPairingOffer else {
            pairingOfferState = .failed("This daemon cannot create a pairing link.")
            return false
        }
        pairingOfferState = .loading
        do {
            let response = try await client.send(DaemonGetPairingOfferRequest(), timeout: .seconds(30))
            if !response.url.isEmpty {
                pairingOfferState = .received(url: response.url, relayEnabled: response.relayEnabled)
            } else if response.relayEnabled {
                pairingOfferState = .failed("Pairing offer unavailable.")
            } else {
                pairingOfferState = .received(url: "", relayEnabled: false)
            }
            return true
        } catch {
            pairingOfferState = .failed(hostSettingsErrorText(error))
            return false
        }
    }

    /// Drops the offer (the Pair device page calls this on close; the URL is a credential).
    public func clearPairingOffer() {
        pairingOfferState = .idle
    }

    /// Enables relay on the daemon (`set_daemon_config_request {relay:{enabled:true}}`).
    /// Gated on `features.relayConfig`; returns false with `error` set when gated out.
    @discardableResult
    public func enableRelay() async -> Bool {
        guard supportsRelayConfig else {
            error = "This daemon cannot be configured for relay."
            return false
        }
        var patch = DaemonConfigPatch()
        patch.relay = .init(enabled: true)
        return await save(patch)
    }

    /// Runs the daemon's whole-host diagnostic (`diagnostics.request`, gated on
    /// `features.daemonDiagnostics`). Returns false without sending anything when the daemon
    /// is not capable; the state becomes `.unsupported` and `error` is untouched. Failures
    /// are stored as `.failed(message)`, never thrown.
    @discardableResult
    public func loadDiagnostics() async -> Bool {
        guard supportsDaemonDiagnostics else {
            diagnosticsState = .unsupported
            return false
        }
        diagnosticsState = .loading
        do {
            let response = try await client.send(
                DaemonDiagnosticsRequest(), timeout: .seconds(120))
            diagnosticsState = .ready(response.diagnostic)
            return true
        } catch {
            diagnosticsState = .failed(hostSettingsErrorText(error))
            return false
        }
    }

    // MARK: Lifecycle

    /// Why a restart did not finish, for the card's error banner. Upstream's copy is
    /// `settings.host.daemon.restart.requestFailedTitle` / `.unableToReconnectTitle` in en.ts:3087-3088.
    public enum RestartError: Sendable, Equatable {
        /// The request never reached the daemon (or the daemon refused it).
        case requestFailed(String)
        /// The request was acknowledged but the daemon never answered again.
        case unableToReconnect
    }

    /// True from the tap until the daemon answers again (or the wait gives up).
    public private(set) var isRestarting = false
    public private(set) var restartError: RestartError?
    /// The daemon's server id, for the restart request's reason string.
    private var serverID: String?

    /// Restarts the daemon and waits for it to answer again.
    ///
    /// A lost answer is the expected path: the daemon may restart before replying, so a
    /// `ConnectionError` with `outcomeUnknown` still counts as acknowledged. The wait then polls a
    /// plain config read until the daemon answers, which is the replacement signal this client
    /// has (upstream polls `daemon.get_status` until the worker pid changes).
    /// Upstream: `packages/app/src/screens/settings/host-page.tsx:558-706`,
    /// `packages/app/src/screens/settings/daemon-lifecycle.ts:27-56`.
    public func restart(killTerminals: Bool = false) async {
        guard !isRestarting else { return }
        restartError = nil
        restartRequiredPaths = []
        isRestarting = true
        defer { isRestarting = false }

        let request = RestartServerRequest(
            reason: serverID.map { "settings_daemon_restart_\($0)" },
            killTerminals: killTerminals)
        do {
            _ = try await client.send(request, timeout: .seconds(10))
        } catch {
            guard (error as? ConnectionError)?.outcomeUnknown == true else {
                restartError = .requestFailed(hostSettingsErrorText(error))
                return
            }
        }

        guard await waitUntilAnswering() else {
            restartError = .unableToReconnect
            return
        }
        restartError = nil
    }

    /// Polls a cheap read until the daemon answers again. Upstream waits up to ten minutes with a
    /// 250 ms poll (`daemon-lifecycle.ts:118-131`); one second is enough for a phone and keeps the
    /// reconnect chatter down.
    private func waitUntilAnswering() async -> Bool {
        let deadline = ContinuousClock.now + .seconds(600)
        while ContinuousClock.now < deadline {
            do {
                let response = try await client.send(
                    GetDaemonConfigRequest(), timeout: .seconds(5))
                config = response.config
                phase = .ready
                return true
            } catch {
                guard error is ConnectionError else { return false }
            }
            try? await Task.sleep(for: .seconds(1))
        }
        return false
    }

    // MARK: Daemon update

    /// The daemon's update phases, plus the two outcomes that outlive the request.
    public enum DaemonUpdateState: Sendable, Equatable {
        case idle
        /// A phase reported by `daemon.update.progress` (or `.starting` until the first one).
        case updating(DaemonUpdatePhase)
        /// The replacement worker answered and reported the installed version.
        case complete(workerVersion: String)
        /// `title` is the card's banner title; `message` is the daemon's or upstream's detail.
        case failed(title: String, message: String)
    }

    public private(set) var daemonUpdate: DaemonUpdateState = .idle
    /// Correlates `daemon.update.progress` with the request this store sent.
    private var activeUpdateRequestId: String?

    private var isUpdatingDaemon: Bool {
        if case .updating = daemonUpdate { return true }
        return false
    }

    /// Updates the daemon to the latest published version and waits for the replacement worker.
    ///
    /// Upstream `updateDaemonFromSettings` (`daemon-lifecycle.ts:61-93`): read the worker's
    /// status, send the update, poll until a different pid answers, then require that worker's
    /// version to equal the one the daemon installed. The update response arrives before the
    /// restart, so it alone is not success.
    public func updateDaemon() async {
        guard !isUpdatingDaemon, supportsSelfUpdate, !desktopManaged else { return }
        guard supportsDaemonStatus else {
            daemonUpdate = .failed(
                title: "Update failed",
                message: "Failed to update the daemon: Update the host to read daemon status.")
            return
        }
        daemonUpdate = .updating(.starting)
        defer { activeUpdateRequestId = nil }
        do {
            let previous = try await readDaemonStatus()
            guard previous.serverId == serverID else {
                throw UpdateFailure(
                    title: "Update failed",
                    message: "Failed to update the daemon: Daemon identity changed.")
            }

            let requestId = "settings_daemon_update_\(previous.serverId)"
            activeUpdateRequestId = requestId
            var request = DaemonUpdateRequest()
            request.requestId = requestId
            // The daemon answers only after npm finishes, which can take minutes on a remote
            // host; upstream gives this call five minutes (daemon-client-core.ts:4728-4749).
            let installed = try await client.send(request, timeout: .seconds(300))
            guard installed.success else {
                throw UpdateFailure(
                    title: "Update failed",
                    message: "Failed to update the daemon: "
                        + (installed.error ?? "Package installation failed"))
            }

            let worker: DaemonGetStatusRequest.Response
            do {
                worker = try await replacementWorker(after: previous)
            } catch {
                throw UpdateFailure(
                    title: "Update failed",
                    message: "Package installed; replacement worker version was not confirmed. "
                        + hostSettingsErrorText(error))
            }
            guard let newVersion = installed.newVersion, let workerVersion = worker.version,
                workerVersion == newVersion
            else {
                throw UpdateFailure(
                    title: "Update failed",
                    message: "Package installed; replacement worker version was not confirmed. "
                        + "Expected installed version \(installed.newVersion ?? "unknown"); "
                        + "observed worker \(worker.version ?? "unknown").")
            }
            daemonUpdate = .complete(workerVersion: workerVersion)
        } catch let failure as UpdateFailure {
            daemonUpdate = .failed(title: failure.title, message: failure.message)
        } catch {
            daemonUpdate = .failed(
                title: "Update failed",
                message: "Failed to update the daemon: \(hostSettingsErrorText(error))")
        }
    }

    private func readDaemonStatus() async throws -> DaemonGetStatusRequest.Response {
        try await client.send(DaemonGetStatusRequest(), timeout: .seconds(60))
    }

    /// Polls until the worker pid changes. While the daemon restarts the socket drops; those
    /// connection failures are expected and retried. A different daemon identity is not.
    private func replacementWorker(
        after previous: DaemonGetStatusRequest.Response
    ) async throws -> DaemonGetStatusRequest.Response {
        let deadline = ContinuousClock.now + .seconds(600)
        while ContinuousClock.now < deadline {
            do {
                let current = try await readDaemonStatus()
                guard current.serverId == previous.serverId else {
                    throw DaemonIdentityChanged()
                }
                if current.pid != previous.pid { return current }
            } catch let error as ConnectionError where isReconnectFailure(error) {
                // Expected while the daemon restarts.
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        throw DaemonReplacementTimeout()
    }

    private func isReconnectFailure(_ error: ConnectionError) -> Bool {
        switch error {
        case .disconnected, .timeout, .closed, .transport: true
        case .rejected, .protocolViolation, .rpcError: false
        }
    }

    private struct UpdateFailure: Error, Sendable {
        var title: String
        var message: String
    }

    private struct DaemonIdentityChanged: LocalizedError, Sendable {
        var errorDescription: String? { "Daemon identity changed." }
    }

    private struct DaemonReplacementTimeout: LocalizedError, Sendable {
        var errorDescription: String? {
            "Replacement worker could not be confirmed. Check daemon status and logs."
        }
    }

    // MARK: Presence

    /// Starts the 15 s heartbeat and sends one immediately. Call when the app becomes active.
    public func startPresence(
        deviceType: PresenceDeviceType = .mobile, focusedAgentId: String? = nil, appVisible: Bool = true
    ) {
        guard !isPresenting else {
            updatePresence(focusedAgentId: focusedAgentId, appVisible: appVisible)
            return
        }
        self.deviceType = deviceType
        focusAgent(focusedAgentId)
        self.appVisible = appVisible
        self.appVisibilityChangedAt = nil
        isPresenting = true
        sendHeartbeat()

        let interval = heartbeatInterval
        presenceTask = Task { [weak self] in
            while !Task.isCancelled {
                do {
                    try await Task.sleep(for: interval)
                } catch {
                    return
                }
                guard let self else { return }
                self.sendHeartbeat()
            }
        }
    }

    /// The user focused an agent (or closed the conversation when nil). Sends immediately.
    public func updateFocus(_ agentId: String?) {
        focusAgent(agentId)
        guard isPresenting else { return }
        sendHeartbeat()
    }

    /// The user focused a terminal (or left it when nil). Sends immediately on a real change.
    /// Upstream: packages/app/src/hooks/client-activity-tracker.ts:84-89 (`setFocusedTerminalId`
    /// sends only when the id changes). A focused terminal clears the focused agent, as upstream's
    /// pane focus does: both ids come from the pane's active tab (workspace-screen.tsx:1503-1508).
    public func updateTerminalFocus(_ terminalId: String?) {
        let clearsAgent = terminalId != nil && focusedAgentId != nil
        let restoresAgent = terminalId == nil && focusedTerminalId != nil
        guard focusedTerminalId != terminalId || clearsAgent else { return }
        if terminalId != nil {
            if let focusedAgentId { agentBeforeTerminal = focusedAgentId }
            focusedAgentId = nil
        } else if restoresAgent {
            focusedAgentId = agentBeforeTerminal
        }
        focusedTerminalId = terminalId
        guard isPresenting else { return }
        sendHeartbeat()
    }

    /// The app moved between foreground and background. Sends immediately on a real change.
    public func updateVisibility(_ visible: Bool) {
        guard appVisible != visible else { return }
        appVisible = visible
        appVisibilityChangedAt = Self.timestamp()
        guard isPresenting else { return }
        sendHeartbeat()
    }

    /// One call for focus and visibility changes together, e.g. from a scene-phase handler.
    public func updatePresence(focusedAgentId: String?, appVisible: Bool) {
        let visibilityChanged = self.appVisible != appVisible
        focusAgent(focusedAgentId)
        self.appVisible = appVisible
        if visibilityChanged { appVisibilityChangedAt = Self.timestamp() }
        guard isPresenting else { return }
        sendHeartbeat()
    }

    /// Stops the heartbeat. Call when the app goes away or the host is removed.
    public func stopPresence() {
        isPresenting = false
        presenceTask?.cancel()
        presenceTask = nil
    }

    // MARK: Push

    /// Registers an Expo push token. Fire-and-forget: the daemon sends no response.
    ///
    /// `preferences` is attached only when the host advertises `pushNotificationPreferences`;
    /// older daemons get the token alone, matching upstream's `register` in
    /// `push-notifications/internal/subscriptions.ts`.
    public func registerPushToken(
        _ token: String, preferences: NotificationPreferences? = nil
    ) async {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            error = "A push token is required."
            return
        }
        let payload = supportsPushNotificationPreferences ? preferences : nil
        do {
            try await client.send(RegisterPushToken(token: trimmed, preferences: payload))
            error = nil
        } catch {
            self.error = hostSettingsErrorText(error)
        }
    }

    /// Revokes a push token. Returns false with `error` set when the host cannot revoke tokens.
    @discardableResult
    public func unregisterPushToken(_ token: String) async -> Bool {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            error = "A push token is required."
            return false
        }
        guard supportsPushTokenRevocation else {
            error = "This host cannot revoke push tokens."
            return false
        }
        do {
            _ = try await client.send(PushUnregisterRequest(token: trimmed))
            error = nil
            return true
        } catch {
            self.error = hostSettingsErrorText(error)
            return false
        }
    }

    // MARK: HostSession handoff

    /// Called once per `server_info`; capability flags are read here and nowhere else.
    /// A call after the first means a reconnect, so cached slash commands are dropped and
    /// refetched on next use (upstream invalidates the providers snapshot on reconnect,
    /// whose update path invalidates commands the same way).
    internal func serverInfoChanged(_ info: ServerInfo?) {
        supportsProfiles = info?.hasFeature("agentProfiles") ?? false
        supportsShownModels = info?.hasFeature("providerShownModels") ?? false
        supportsPushTokenRevocation = info?.hasFeature("pushTokenRevocation") ?? false
        supportsPushNotificationPreferences = info?.hasFeature("pushNotificationPreferences") ?? false
        supportsDaemonDiagnostics = info?.hasFeature("daemonDiagnostics") ?? false
        supportsPairingOffer = info?.hasFeature("daemonStatusRpc") ?? false
        supportsRelayConfig = info?.hasFeature("relayConfig") ?? false
        supportsProviderRemoval = info?.hasFeature("providerRemoval") ?? false
        supportsProviderInstallation = info?.hasFeature("providerInstallation") ?? false
        supportsIdleRuntimeCleanup = info?.hasFeature("idleRuntimeCleanupSetting") ?? false
        supportsResumeOnStartup = info?.hasFeature("resumeOnStartupSetting") ?? false
        supportsDaemonToolsConfig = info?.hasFeature("daemonToolsConfig") ?? false
        supportsMetadataInstructions = info?.hasFeature("metadataGenerationInstructions") ?? false
        supportsConfigReload = info?.hasFeature("daemonConfigReload") ?? false
        terminalsSurviveRestart = info?.hasFeature("terminalsSurviveRestart") ?? false
        supportsSelfUpdate = info?.hasFeature("daemonSelfUpdate") ?? false
        supportsDaemonStatus = info?.hasFeature("daemonStatusRpc") ?? false
        desktopManaged = info?.desktopManaged == true
        serverID = info?.serverId
        if !supportsDaemonDiagnostics, diagnosticsState != .loading {
            diagnosticsState = .unsupported
        }
        if hasSeenServerInfo {
            invalidateCommands()
            resubscribeProviderUpdates()
        } else {
            hasSeenServerInfo = true
        }
    }

    /// The daemon drops every subscription with the socket. Reopen the update subscriptions for
    /// providers whose detail page is still open; their snapshots carry anything missed while
    /// disconnected. The old ids are dead, so they are cleared rather than released.
    private func resubscribeProviderUpdates() {
        providerUpdateSubscriptionIds = [:]
        guard supportsProviderInstallation, !observedProviderUpdates.isEmpty else { return }
        let providers = observedProviderUpdates
        Task {
            for provider in providers {
                await observeProviderUpdate(provider)
            }
        }
    }

    /// Pushed `status` messages this ticket owns. `daemon_config_changed` carries the full config.
    /// `providers_snapshot_update` diffs the provider catalogue against the last seen entries:
    /// a change in a field that can alter an agent's command list (status, enabled, source,
    /// models, modes, defaultModeId — upstream's `relevant` predicate in
    /// `agent-commands/cache/index.ts`) invalidates the cached commands. The first update
    /// only seeds the baseline, matching upstream ignoring initial discovery.
    internal func handle(messageType: String, raw: Data) {
        switch messageType {
        case "status":
            guard
                let changed = try? JSONDecoder().decode(
                    SessionPayloadEnvelope<DaemonConfigChanged>.self, from: raw
                ).payload,
                changed.status == "daemon_config_changed"
            else { return }
            config = changed.config
            if phase != .loading { phase = .ready }
        case "providers_snapshot_update":
            handleProvidersSnapshotUpdate(raw)
        case "provider.installation.update.progress":
            handleProviderUpdateProgress(raw)
        case "provider.installation.update.cleared":
            handleProviderUpdateCleared(raw)
        case "daemon.update.progress":
            guard
                case .updating = daemonUpdate,
                let progress = try? JSONDecoder().decode(
                    SessionPayloadEnvelope<DaemonUpdateProgress>.self, from: raw
                ).payload,
                progress.requestId == activeUpdateRequestId
            else { return }
            daemonUpdate = .updating(progress.phase)
        default:
            return
        }
    }

    /// Folds one progress frame into the provider's update and follows it. The frame's output is
    /// only what is new since the previous progress, so the fold appends and bounds it.
    private func handleProviderUpdateProgress(_ raw: Data) {
        guard
            let progress = try? JSONDecoder().decode(
                SessionPayloadEnvelope<ProviderInstallationUpdateProgress>.self, from: raw
            ).payload
        else { return }
        var state = providerUpdates[progress.provider] ?? ProviderUpdateState()
        let update = ProviderInstallationUpdate.applying(progress, to: state.current)
        state.current = update
        providerUpdates[progress.provider] = state
        followProviderUpdate(update, provider: progress.provider)
    }

    /// A refresh dropped a failed update; clear it only when it is still the one on screen.
    private func handleProviderUpdateCleared(_ raw: Data) {
        guard
            let cleared = try? JSONDecoder().decode(
                SessionPayloadEnvelope<ProviderInstallationUpdateCleared>.self, from: raw
            ).payload
        else { return }
        var state = providerUpdates[cleared.provider] ?? ProviderUpdateState()
        if state.current?.operation.id == cleared.operationId {
            state.current = nil
        }
        providerUpdates[cleared.provider] = state
    }

    private func handleProvidersSnapshotUpdate(_ raw: Data) {
        guard
            let update = try? JSONDecoder().decode(
                SessionPayloadEnvelope<ProvidersSnapshotUpdate>.self, from: raw
            ).payload
        else { return }
        let current = Dictionary(
            uniqueKeysWithValues: update.entries.map { ($0.provider, $0) })
        if let baseline = providerSnapshotBaseline {
            if Self.relevantProviderChange(from: baseline, to: current) {
                invalidateCommands()
            }
        }
        providerSnapshotBaseline = current
    }

    /// The upstream `relevant` comparison: only status, enabled, source, models, modes and
    /// defaultModeId can change what `list_commands_request` would return. Label, error
    /// text and fetched-at churn must not refetch.
    private static func relevantProviderChange(
        from previous: [String: ProviderSnapshotEntry], to current: [String: ProviderSnapshotEntry]
    ) -> Bool {
        guard previous.count == current.count else { return true }
        for (provider, entry) in current {
            guard let before = previous[provider] else { return true }
            if before.status != entry.status
                || before.enabled != entry.enabled
                || before.source != entry.source
                || before.models != entry.models
                || before.modes != entry.modes
                || before.defaultModeId != entry.defaultModeId
            {
                return true
            }
        }
        return false
    }

    // MARK: Internals

    /// A focused agent clears the focused terminal; a nil agent leaves the terminal alone.
    private func focusAgent(_ agentId: String?) {
        focusedAgentId = agentId
        agentBeforeTerminal = agentId
        if agentId != nil { focusedTerminalId = nil }
    }

    private func sendHeartbeat() {
        let now = Date()
        lastPresenceSentAt = now
        presenceSentCount += 1
        let message = ClientHeartbeat(
            deviceType: deviceType,
            focusedAgentId: focusedAgentId,
            focusedTerminalId: focusedTerminalId,
            lastActivityAt: Self.timestamp(now),
            appVisible: appVisible,
            appVisibilityChangedAt: appVisibilityChangedAt)
        let client = self.client
        Task {
            try? await client.send(message)
        }
    }

    private static func timestamp(_ date: Date = .now) -> String {
        date.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

/// One readable line for an error, for `error` and phases.
private func hostSettingsErrorText(_ error: Error) -> String {
    if let error = error as? LocalizedError, let description = error.errorDescription {
        return description
    }
    return String(describing: error)
}
