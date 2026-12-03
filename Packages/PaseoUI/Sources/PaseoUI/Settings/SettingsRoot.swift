#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The Settings sheet: SheetScaffold provides the header and the `NavigationStack`; every page
/// pushes onto it, so back and swipe-back reach the parent (audit C #10).
///
/// The Host section scopes to one saved host. Picking another host there opens a settings-only
/// connection for it (ST13) instead of switching the workspace's live host, matching upstream's
/// `HostPicker` + `handleSelectHost` (`settings-screen.tsx:844-1000`, `:1346`): the choice only
/// swaps the host segment, and it survives section navigation and Back for the Settings visit.
struct SettingsRoot: View {
    let session: HostSession
    var onDisconnect: () -> Void
    /// A legacy `/h/<serverID>/settings` link lands on the host's settings page (upstream's
    /// compat redirect goes to `/settings/hosts/<id>/daemon`); the root is pushed once on open.
    let initialRoute: SettingsRoute?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.hostSwitch) private var hostSwitch
    @AppStorage(ClaudeAppearance.storageKey) private var appearance = ClaudeAppearance.system.rawValue
    @AppStorage(PaseoTerminalScrollback.storageKey) private var terminalScrollback =
        PaseoTerminalScrollback.defaultValue

    @State private var confirmDisconnect = false
    /// The host chosen in the Settings picker. Nil follows the connected host, which is what a
    /// new visit seeds from (upstream's workspace-host default). Kept for the whole view, so
    /// pushing a section and coming back does not reset an explicit choice.
    @State private var selectedSettingsHostID: UUID?
    /// The settings-only session for a host that is not the connected one. Loaded on demand and
    /// never becomes the app's live session.
    @State private var remoteSession: HostSession?
    @State private var remoteSessionHostID: UUID?
    @State private var scopeFailed = false
    /// The route a link pushed, if any. Non-nil on the first mount opens that page.
    @State private var pushedInitialRoute: SettingsRoute?

    // MARK: Host scope

    private var hosts: [HostSwitchEntry] { hostSwitch?.hosts ?? [] }

    private var currentHostID: UUID? { hostSwitch?.currentEntry?.id }

    /// The usable picker choice. A saved host can disappear between the pick and the next body
    /// pass; an id that no longer names a saved host falls back to the connected host instead of
    /// resolving to "host not found" (upstream `resolveActiveHostServerId`, host-connection.ts:125).
    private var selection: UUID? {
        guard let selectedSettingsHostID, hosts.contains(where: { $0.id == selectedSettingsHostID })
        else { return nil }
        return selectedSettingsHostID
    }

    private var scopedHostID: UUID? { selection ?? currentHostID }

    private var isScopedToRemote: Bool {
        guard let scopedHostID, let currentHostID else { return false }
        return scopedHostID != currentHostID
    }

    /// The session every host-scoped row and page reads. The connected host reuses the live
    /// session; another host waits for its settings-only session. A cached remote session whose
    /// socket has closed (the live host switched away, or its cached session was torn down) is
    /// not a usable session; the prepare task reloads it.
    private var activeSession: HostSession? {
        guard isScopedToRemote else { return session }
        guard remoteSessionHostID == scopedHostID, remoteSessionConnected else { return nil }
        return remoteSession
    }

    private var remoteSessionConnected: Bool {
        guard let remoteSession else { return false }
        if case .connected = remoteSession.connection { return true }
        return false
    }

    /// What `prepareScope` depends on. The connection flag is part of it so a settings-only
    /// socket that drops re-runs the prepare (reconnect or Retry) instead of leaving the page on
    /// "Connecting to host…" forever.
    private struct ScopeTaskKey: Equatable {
        let selected: UUID?
        let current: UUID?
        let remoteConnected: Bool
    }

    private var scopeTaskKey: ScopeTaskKey {
        ScopeTaskKey(
            selected: selectedSettingsHostID, current: currentHostID,
            remoteConnected: remoteSessionConnected)
    }

    private var scopedHost: HostSwitchEntry? {
        guard let scopedHostID else { return nil }
        return hosts.first { $0.id == scopedHostID }
    }

    private var scopedHostLabel: String {
        scopedHost?.label ?? session.serverInfo?.hostname ?? "Paseo host"
    }

    /// The host the Disconnect button acts on: always the live workspace host, which is not the
    /// one shown while another host is scoped. Naming it keeps the danger action honest.
    private var liveHostLabel: String {
        hostSwitch?.currentEntry?.label ?? session.serverInfo?.hostname ?? "this host"
    }

    /// Names the live host when Settings is showing another one, so the row cannot read as
    /// closing the scoped host's connection.
    private var disconnectTitle: String {
        isScopedToRemote ? "Disconnect from \(liveHostLabel)" : "Disconnect"
    }

    init(
        session: HostSession, onDisconnect: @escaping () -> Void,
        initialRoute: SettingsRoute? = nil
    ) {
        self.session = session
        self.onDisconnect = onDisconnect
        self.initialRoute = initialRoute
        _pushedInitialRoute = State(initialValue: initialRoute)
    }

    var body: some View {
        SheetScaffold("Settings", detents: .large) {
            PageList {
                Section {
                    routeRow(
                        .general, value: appearance,
                        identifier: "settings.route.general")
                    routeRow(.sidebar, identifier: "settings.route.sidebar")
                    routeRow(
                        .terminal, value: scrollbackSummary,
                        identifier: "settings.route.terminal")
                } header: {
                    PageSectionHeader("App")
                }
                Section {
                    if !hosts.isEmpty {
                        hostScopeRow
                    }
                    if let activeSession {
                        if case .failed = activeSession.hostSettings.phase {
                            InlineBanner(
                                .failure, title: "Couldn't load host settings",
                                action: ("Try again", { retryHostSettings(activeSession) })
                            )
                            .panelRow()
                        }
                        routeRow(
                            .overview, value: activeSession.serverInfo?.hostname ?? "Paseo host",
                            identifier: "settings.route.overview")
                        routeRow(.hosts, value: hostsSummary, identifier: "settings.route.hosts")
                        routeRow(.devices, identifier: "settings.route.devices")
                        if activeSession.hostSettings.supportsPairingOffer {
                            routeRow(.pairDevice, identifier: "settings.route.pairDevice")
                        }
                        routeRow(
                            .agents, value: agentsSummary(activeSession),
                            identifier: "settings.route.agents")
                        routeRow(
                            .metadata, value: metadataSummary(activeSession),
                            identifier: "settings.route.metadata")
                        routeRow(
                            .voice, value: voiceSummary(activeSession),
                            identifier: "settings.route.voice")
                        routeRow(
                            .workspaces, value: workspacesSummary(activeSession),
                            identifier: "settings.route.workspaces")
                        routeRow(
                            .usage, value: usageSummary(activeSession),
                            identifier: "settings.route.usage")
                        routeRow(
                            .projects, value: projectCountLine(activeSession),
                            identifier: "settings.route.projects")
                        routeRow(
                            .providers, value: providersSummary(activeSession),
                            identifier: "settings.route.providers")
                        routeRow(.plugins, identifier: "settings.route.plugins")
                    } else if scopeFailed {
                        InlineBanner(
                            .failure, title: "Couldn't connect to this host",
                            action: ("Try again", retryScope)
                        )
                        .panelRow()
                    } else {
                        ListRow(title: "Connecting to host…", accessory: .progress)
                            .panelRow()
                    }
                } header: {
                    PageSectionHeader("Host")
                } footer: {
                    if isScopedToRemote {
                        Text(
                            "Showing settings for \(scopedHostLabel). Your workspace stays connected to its own host."
                        )
                    }
                }
                Section {
                    routeRow(.about, value: versionLine, identifier: "settings.route.about")
                    routeRow(.diagnostics, identifier: "settings.route.diagnostics")
                    routeRow(.help, identifier: "settings.route.help")
                } header: {
                    PageSectionHeader("About")
                }
                Section {
                    Button(role: .destructive) {
                        confirmDisconnect = true
                    } label: {
                        // The action closes the live connection, so name that host whenever
                        // Settings is showing a different one.
                        Text(disconnectTitle)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .frame(minHeight: 44)
                            .contentShape(.rect)
                    }
                    .panelRow()
                    .accessibilityIdentifier("settings.disconnect")
                    // On the trigger, not the sheet, so the dialog animates from the button.
                    .confirmationDialog(
                        "Disconnect from \(liveHostLabel)?",
                        isPresented: $confirmDisconnect,
                        titleVisibility: .visible
                    ) {
                        Button("Disconnect", role: .destructive) {
                            onDisconnect()
                            dismiss()
                        }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(
                            "The connection to \(liveHostLabel) will be closed. Your settings are kept."
                        )
                    }
                }
            }
            .navigationDestination(for: SettingsRoute.self) { route in
                destination(route)
            }
            // A deep link's page on top of the root; nil on every normal open.
            .navigationDestination(item: $pushedInitialRoute) { route in
                destination(route)
            }
        }
        // Re-runs when the picker or the live host changes, and when the settings-only socket
        // drops, so the host section swaps to the chosen host's session (or surfaces Retry)
        // instead of waiting on a dead connection. Follows upstream's visit-scoped choice.
        .task(id: scopeTaskKey) {
            await prepareScope()
        }
        // The live host changed (Settings → Hosts switch, a forget-and-reconnect, a deep link):
        // a cached settings-only session may now be the live one or have been torn down, so
        // drop it and let the prepare task reload for the new scope.
        .onChange(of: currentHostID) { _, _ in
            remoteSession = nil
            remoteSessionHostID = nil
            scopeFailed = false
        }
        // Every presentation path (the sidebar's sheet, the shell's deep-link sheet, any future
        // one) opens settings-only sockets through `settingsSession`; close them when this root
        // goes away, or they live for the rest of the app run.
        .onDisappear { hostSwitch?.endSettingsSessions() }
    }

    // MARK: Host picker

    /// The picker trigger, upstream's `settings-host-picker`: a quiet row that opens the saved
    /// hosts. Selecting a row only rescopes Settings; it never calls `switchTo`.
    private var hostScopeRow: some View {
        Menu {
            ForEach(hosts) { host in
                Button {
                    selectHost(host.id)
                } label: {
                    if host.id == scopedHostID {
                        Label(host.label, systemImage: "checkmark")
                    } else {
                        Text(host.label)
                    }
                }
            }
        } label: {
            ListRow(
                title: "Configure host",
                subtitle: scopedHostLabel,
                systemImage: "server.rack",
                accessory: .disclosure(isScopedToRemote ? "Settings only" : nil)
            )
            .contentShape(.rect)
        }
        .panelRow()
        .accessibilityLabel("Configure host, \(scopedHostLabel)")
        .accessibilityIdentifier("settings.host.scope")
    }

    private func selectHost(_ id: UUID) {
        selectedSettingsHostID = id == currentHostID ? nil : id
        scopeFailed = false
    }

    // MARK: Scope loading

    /// Loads the session the Host section reads. The connected host is already live; another
    /// saved host gets a settings-only session from the app. Mirrors upstream's per-host runtime
    /// client, kept lazily here because iOS holds one live connection.
    private func prepareScope() async {
        guard isScopedToRemote, let scopedHostID else {
            await prepare(session)
            return
        }
        if remoteSessionHostID != scopedHostID || !remoteSessionConnected {
            remoteSessionHostID = nil
            remoteSession = nil
            scopeFailed = false
            let loaded = await hostSwitch?.settingsSession(scopedHostID)
            guard !Task.isCancelled else { return }
            guard let loaded else {
                scopeFailed = true
                return
            }
            // A socket that came back already closed is a failure, not a permanent spinner.
            guard case .connected = loaded.connection else {
                remoteSession = nil
                remoteSessionHostID = nil
                scopeFailed = true
                return
            }
            remoteSession = loaded
            remoteSessionHostID = scopedHostID
        }
        if let remoteSession {
            await prepare(remoteSession)
        }
    }

    /// What a host section needs before it can render: config, the provider catalogue (Providers
    /// page) and the project directory (Projects page). The live session already has these; an
    /// auxiliary one does not.
    private func prepare(_ session: HostSession) async {
        let settings = session.hostSettings
        if settings.config == nil, settings.phase != .loading {
            await settings.load()
        }
        // Host-wide settings must read the global catalogue, not whichever workspace scope the
        // composer loaded last (a profile could otherwise name a model the host cannot run).
        if session.agentControl.phase == .idle || session.agentControl.catalogScopeCwd != nil {
            await session.agentControl.loadCatalog(cwd: nil)
        }
        if !session.workspaceDirectory.hasLoaded {
            await session.workspaceDirectory.start()
        }
    }

    private func retryScope() {
        remoteSession = nil
        remoteSessionHostID = nil
        scopeFailed = false
        Task { await prepareScope() }
    }

    // MARK: Destinations

    @ViewBuilder private func destination(_ route: SettingsRoute) -> some View {
        // App-level pages and the saved-hosts list stay on the live session. HostsPage switches
        // through the app context (SA47 keeps every connected host's session, so a switch no
        // longer tears the current one down).
        switch route {
        case .general: GeneralPage(session: session)
        case .sidebar: SidebarPage()
        case .terminal: TerminalPage(session: session)
        case .hosts: HostsPage()
        case .hostDetail(let id): HostDetailPage(session: session, hostID: id)
        default:
            if let activeSession {
                hostDestination(route, session: activeSession)
            } else {
                scopeUnavailablePage
            }
        }
    }

    @ViewBuilder private func hostDestination(
        _ route: SettingsRoute, session: HostSession
    ) -> some View {
        switch route {
        case .overview: OverviewPage(session: session)
        case .devices: DevicesPage(session: session)
        case .pairDevice: PairDevicePage(session: session)
        case .agents: AgentsPage(session: session)
        case .metadata: MetadataPage(session: session)
        case .metadataModel: MetadataModelPage(session: session)
        case .voice: VoicePage(session: session)
        case .workspaces: WorkspacesPage(session: session)
        case .usage: UsagePage(session: session)
        case .projects: ProjectsPage(session: session)
        case .project(let id): ProjectPage(session: session, projectID: id)
        case .providers: ProvidersPage(session: session)
        case .provider(let id): ProviderPage(session: session, providerID: id)
        case .plugins: PluginGalleryPage(session: session)
        case .plugin(let id): PluginSettingsPage(session: session, pluginID: id)
        case .pluginListing(let id): PluginListingPage(session: session, listingID: id)
        case .about: AboutPage(session: session)
        case .diagnostics: DiagnosticsPage(session: session)
        case .help: HelpPage(session: session)
        default: EmptyView()
        }
    }

    /// A host route pushed before its settings-only session arrived (or after it failed).
    @ViewBuilder private var scopeUnavailablePage: some View {
        PageList {
            if scopeFailed {
                InlineBanner(
                    .failure, title: "Couldn't connect to this host",
                    action: ("Try again", retryScope)
                )
                .panelRow()
            } else {
                LoadingState("Connecting to host…")
                    .frame(minHeight: 180)
                    .panelRow()
            }
        }
    }

    // MARK: Rows

    private func routeRow(_ route: SettingsRoute, value: String? = nil, identifier: String) -> some View {
        PageLink(
            route,
            title: route.title ?? "",
            systemImage: route.symbol,
            detail: value
        )
        .accessibilityIdentifier(identifier)
    }

    // MARK: Summaries

    private var scrollbackSummary: String {
        switch terminalScrollback {
        case 1_000: "1,000 lines"
        case 5_000: "5,000 lines"
        case 10_000: "10,000 lines"
        default: "2,000 lines"
        }
    }

    private var hostsSummary: String {
        let count = hostSwitch?.hosts.count ?? 0
        return count == 0 ? "None" : "\(count) saved"
    }

    /// A host-config summary's detail: the value once the config is in, "Loading…" while it
    /// loads, "Couldn't load" when it failed (the section's banner offers Try again), and
    /// nothing when the value is genuinely absent. A bare dash told those four apart by nothing.
    private func hostDetail(
        _ session: HostSession, _ value: (HostSettingsStore) -> String?
    ) -> String? {
        let settings = session.hostSettings
        if settings.config != nil { return value(settings) }
        switch settings.phase {
        case .idle, .loading: return "Loading…"
        case .failed: return "Couldn't load"
        case .ready: return nil
        }
    }

    private func retryHostSettings(_ session: HostSession) {
        Task { await session.hostSettings.load() }
    }

    private func agentsSummary(_ session: HostSession) -> String? {
        hostDetail(session) { settings in
            AgentToolsConfig.resolve(
                config: settings.config,
                supportsToolsConfig: settings.supportsDaemonToolsConfig
            ).enabled ? "Tools on" : "Tools off"
        }
    }

    private func metadataSummary(_ session: HostSession) -> String? {
        hostDetail(session) {
            ($0.config?.metadataGeneration?.providers.isEmpty ?? true) ? "Automatic" : "Manual"
        }
    }

    private func workspacesSummary(_ session: HostSession) -> String? {
        hostDetail(session) {
            $0.config?.autoArchiveAfterMerge == true ? "Auto-archive" : "Manual"
        }
    }

    /// The daemon's usage policy, the one fact the host settings know before the reports load.
    private func usageSummary(_ session: HostSession) -> String? {
        hostDetail(session) { settings in
            settings.config?.usage?.enabled == false ? "Off" : "On"
        }
    }

    private func projectCountLine(_ session: HostSession) -> String {
        let count = session.workspaceDirectory.projects.count
        return String(
            AttributedString(localized: "^[\(count) project](inflect: true)", bundle: #bundle).characters)
    }

    private func providersSummary(_ session: HostSession) -> String {
        let count = session.agentControl.providers.count
        return String(
            AttributedString(localized: "^[\(count) provider](inflect: true)", bundle: #bundle).characters)
    }

    private func voiceSummary(_ session: HostSession) -> String? {
        hostDetail(session) { _ in
            guard let speech = session.voiceSettings.speechSettings else { return nil }
            let dictation = speech.dictationEnabled ? "Dictation on" : "Dictation off"
            let voiceMode = speech.voiceModeEnabled ? "Voice on" : "Voice off"
            return "\(dictation) · \(voiceMode)"
        }
    }

    private var versionLine: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        switch (short, build) {
        case let (short?, build?): return "\(short) (\(build))"
        case let (short?, nil): return short
        default: return "Unknown"
        }
    }
}
#endif
