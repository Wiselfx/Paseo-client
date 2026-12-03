import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// Everything the UI knows about one connected daemon. Views read it; they never touch PaseoKit.
///
/// Owns the event loop: routes `agent_stream` deltas to open conversations, keeps the agent list
/// live from `agent_update`, and restores subscriptions and catches up after a reconnect.
///
/// IMPLEMENTATION TICKET: docs/tickets/T4-observable-store.md
@MainActor @Observable
public final class HostSession {
    public private(set) var connection: ConnectionState = .idle
    /// The same state, shared with stores that wait for the host (Files, Skills, folder browser)
    /// and with views that key a load task on `connectedGeneration`.
    public let connectionGate: ConnectionGate
    /// True from the moment a reconnect is answered until every open conversation has caught up
    /// with the daemon. A reconnected chat is not current until that catch-up lands, so the shell's
    /// standing status keeps reporting progress across the hand-off from `Reconnecting` to
    /// `Updating messages`. Upstream: `packages/app/src/timeline/sync-status.tsx`.
    public private(set) var isResyncing = false
    public private(set) var serverInfo: ServerInfo?
    /// Newest activity first (`updatedAt` descending). Archived agents are excluded.
    public private(set) var agents: [AgentSnapshot] = []
    /// True after the first successful active-agent fetch. Until then an empty `agents` means
    /// "not loaded", not "no agents": a schedule target must not read as deleted at startup.
    public private(set) var hasLoadedAgents = false
    /// Ids of agents the live socket reported as archived (an `agent_update` upsert with an
    /// `archivedAt`). `agents` excludes them, so without this a heartbeat whose target was
    /// archived while the app ran would be marked gone.
    public private(set) var archivedAgentIds: Set<String> = []

    /// Ids that prove an agent still exists: the active directory plus archived agents the
    /// socket reported or the archive-inclusive history store has loaded. Nil until the active
    /// directory has loaded once, so a missing id is never read as deleted before that.
    /// Upstream's schedules screen resolves targets against `useAggregatedAgents({ includeArchived: true })`
    /// and guards on `hasEverLoadedAgentDirectory` (`schedules-screen.tsx:68-92`).
    public var knownAgentIdsIncludingArchived: Set<String>? {
        guard hasLoadedAgents else { return nil }
        var ids = Set(agents.map(\.id))
        ids.formUnion(archivedAgentIds)
        ids.formUnion(agentLifecycle.entries.map(\.id))
        return ids
    }
    /// Agents with status `.running`. Maintained on every `agents` change, so views observe one
    /// number instead of scanning the list.
    public private(set) var runningAgentCount = 0
    /// Sum of `pendingPermissions.count` over `agents`.
    public private(set) var pendingPermissionCount = 0
    /// Agents with `requiresAttention == true`.
    public private(set) var attentionCount = 0
    /// Project placement by agent id, for grouping and titles.
    public private(set) var projects: [String: ProjectPlacement] = [:]
    /// The sidebar's live project/workspace directory.
    public private(set) var workspaceDirectory: WorkspaceDirectory
    /// Last error from loading the agent list, for display.
    public private(set) var agentsError: String?
    /// Provider plan usage reports for this host (e.g. Claude/Copilot windows).
    public let hostUsage: HostUsageStore
    /// Connected clients and inbound daemon links (Settings → Devices), gated on
    /// `features.connectedClients`.
    public let connectedClients: ConnectedClientsStore
    /// The host's plugin directory, proxied from its configured registry (SN23).
    public let pluginCatalog: PluginCatalog
    /// Installed plugins, and install / update / uninstall against the host (SN24).
    public let pluginInstall: PluginInstallStore
    /// The captured stdout/stderr tail of one plugin's subprocess (SN26).
    public let pluginLogs: PluginLogsStore
    /// Live terminals and workspace scripts for every opened workspace.
    public let terminals: TerminalsStore
    /// Tunnel providers and per-script tunnel actions for workspace services (Tunnels lane).
    public let scriptTunnels: ScriptTunnelStore
    /// Provider catalogue, agent creation, and live permission routing.
    public private(set) var agentControl: AgentControlStore
    /// Schedules and heartbeats. No live push: the schedules screen calls `load()`.
    public let schedules: SchedulesStore
    /// Host config, presence, slash commands and push registration for this daemon.
    public private(set) var hostSettings: HostSettingsStore
    /// Tailscale status and the switch that adds or removes this host's tailnet listener.
    public let tailscale: TailscaleStore
    /// Host Voice settings + local speech models (M13). Reads/writes through hostSettings.
    public let voiceSettings: VoiceSettingsStore
    /// Orchestration skills: install/update/uninstall and the selection the daemon installs.
    public let agentSkills: AgentSkillsStore
    /// Realtime voice mode transport + playback state machine (M15).
    public let voiceSession: VoiceModeSession
    /// Worktree setup observation (running/failed/blocked snapshot per workspace).
    public let setupObservation: WorkspaceSetupObservationStore
    /// Socket-wide event subscription for pushes the other subscriptions don't carry
    /// (provider snapshots, permissions, script status, subagent and background-work updates).
    public let ownedEvents: OwnedEventSubscription
    /// The host's durable per-agent message queues (`features.agentMessageQueue`). On a daemon
    /// without the feature this store stays idle and the client-only queue keeps running.
    public let agentQueue: AgentQueueStore
    /// Project `paseo.json` read/write + project icons (Settings → host → Projects → Project).
    public let projectConfig: ProjectConfigStore
    public let projectIcons: ProjectIconStore
    /// Shared T14 upload channel for "paste a file into the terminal" (progress observable, one
    /// upload at a time). Per-conversation uploads are separate instances on each ConversationStore.
    public let fileUploader: ConversationUpload
    /// Git extras for open workspaces: modern diffs, discard, branches, PR badge, live files.
    public let gitExtras: GitExtrasStore
    /// History and lifecycle: archived agents, archive/unarchive/delete.
    public let agentLifecycle: AgentLifecycleStore
    /// Deduped notification intents from agent and terminal attention events (M10).
    public let attention: AttentionCenter
    /// The label catalog for this host (name + color). Assignments live on the workspace rows.
    public let labels: WorkspaceLabelsStore
    /// M2.13: lazy worktree-setup probe powering the sidebar's "Set up worktree scripts" callout.
    public let projectSetupProbe: ProjectSetupProbe
    /// Recent provider sessions and importing one into a Paseo agent (M11).
    public let importSession: ImportSessionStore
    /// Forge issue/PR search for the composer's attach picker (M12).
    public let forgeSearch: ForgeSearchStore
    /// Daemon dictation stream senders (DV2). The chat and draft composers each own one; the
    /// session broadcasts the daemon's `dictation_stream_*` pushes to them.
    let dictationStreams: DictationStreamDispatcher

    /// Assembles the daemon's streamed file reads (`FileBegin`/`FileChunk…`/`FileEnd`), keyed by
    /// request id. One per connection: every checkout's file store registers its reads here, and
    /// the event loop hands the binary frames over. Upstream:
    /// `packages/client/src/daemon-client.ts:7581`.
    internal let binaryFileReads: BinaryFileReads

    private let client: any DaemonClient
    /// The socket this session speaks through, for stores in this module that own their own
    /// request/response state (e.g. `WorkspaceRecoveryStore`). Not public: views still never send.
    internal var daemonClient: any DaemonClient { client }
    /// Whether the daemon is reached through the relay (G2 §12): relay traffic is slow and
    /// metered, so large media waits for a tap. The same endpoint flag the upload chunking
    /// (R18) already keys off.
    public var isRelayConnection: Bool {
        (client as? DaemonConnection)?.endpoint.relay != nil
    }

    /// Round-trip latency of the live socket in milliseconds (ST11's route list). Nil when the
    /// session is not on a `DaemonConnection` or the probe times out. Upstream
    /// `client.measureLatency`: a ping and its pong, never a teardown.
    public func measureLatency() async -> Double? {
        guard let connection = client as? DaemonConnection else { return nil }
        return await connection.measureLatency()
    }

    /// Reconnects without waiting: skips the backoff while reconnecting, and starts a fresh
    /// connect after a refusal (the host may have come back with the same credentials). The
    /// shell calls it on foreground, on a network change and on a slow timer while not connected.
    public func reconnectNow() {
        guard let connection = client as? DaemonConnection else { return }
        switch self.connection {
        case .reconnecting, .connecting:
            // `.connecting` is forwarded too: a handshake stalled while the app was away is
            // replaced at once instead of waiting out its timeout (839d45103b).
            connection.reconnectNow()
        case .failed:
            Task { _ = try? await connection.connect() }
        case .idle, .connected:
            break
        }
    }

    // MARK: Dictation streaming (DV2)

    /// Whether the daemon advertises dictation readiness (`capabilities.voice.dictation`,
    /// usable only when enabled with an empty reason). Dictation falls back to the on-device
    /// recognizer when this is false.
    public var isDaemonDictationReady: Bool {
        serverInfo?.capabilities?.voice?.dictation.isUsable == true
    }

    // MARK: Dictation capability gating (DV3)

    /// Whether the Dictation control may be tapped (upstream `computeIsDictationStartEnabled`):
    /// connected, and the Dictation switch on. The live config is the fresher truth — the
    /// connect-time capability snapshot goes stale when the switch changes mid-session — so it
    /// wins once it has loaded; before that the reported capability decides, and no capability
    /// metadata (old daemon) leaves the legacy path open.
    public var isDictationControlEnabled: Bool {
        guard case .connected = connection else { return false }
        // An env override cannot be read from the editable switch; the reported capability is
        // the only place it shows up, so it becomes the authority.
        if voiceSettings.dictationEnvOverride != nil {
            guard let readiness = serverInfo?.dictationReadiness else { return true }
            return readiness.enabled
        }
        if let enabled = voiceSettings.isDictationEnabled { return enabled }
        guard let readiness = serverInfo?.dictationReadiness else { return true }
        return readiness.enabled
    }

    /// The daemon's reason for dictation being unavailable, when it gives one (upstream
    /// `resolveVoiceUnavailableMessage(…, mode: "dictation")`). A reason (a model still
    /// downloading) blocks even when the switch is on. Nil when dictation can run, the switch
    /// is off, or the host says nothing.
    public var dictationUnavailableReason: String? {
        guard let readiness = serverInfo?.dictationReadiness, readiness.enabled,
            !readiness.isUsable
        else { return nil }
        let reason = readiness.unavailableMessage
        return reason.isEmpty ? nil : reason
    }

    /// Whether a dictation recording may begin (upstream `computeCanStartDictation`): the
    /// control is live and no reason blocks it.
    public var canStartDictation: Bool {
        isDictationControlEnabled && dictationUnavailableReason == nil
    }

    /// One composer's daemon dictation sender. Reused across recordings; registered so the
    /// session can route `dictation_stream_*` pushes and connection changes to it.
    public func makeDictationStreamSender() -> DictationStreamSender {
        let sender = DictationStreamSender(
            client: client,
            isConnected: { [weak self] in
                guard let self else { return false }
                if case .connected = self.connection { return true }
                return false
            })
        dictationStreams.register(sender)
        return sender
    }

    private var conversations: [String: ConversationStore] = [:]
    /// Parsed `updatedAt` per agent id, kept in step with `agents`, so the sort comparator and the
    /// binary-search insertion never parse a date string.
    private var agentDates: [String: Date?] = [:]
    /// Per-agent live-delta coalescers, keyed like `conversations`. A `.timeline` payload is
    /// buffered here and committed once per display frame instead of on every delta.
    private var timelineCoalescers: [String: TimelineCommitCoalescer] = [:]
    private var checkouts: [String: CheckoutStore] = [:]
    /// The agent-list subscription, so a re-fetch can release the previous one on a modern socket.
    private var agentsSubscriptionId: String?
    /// The timeline subscription, so a changed viewed set can release the previous one.
    private var timelineSubscriptionId: String?
    private var stateTask: Task<Void, Never>?
    private var eventTask: Task<Void, Never>?
    private var isStarted = false
    /// True after a `.reconnecting` state; the next `.connected` must resync.
    private var sawReconnect = false

    /// `client` should already be connected (the app calls `DaemonConnection.connect()` first,
    /// so it can show login errors before this exists).
    public init(client: any DaemonClient) {
        let connectionGate = ConnectionGate()
        self.connectionGate = connectionGate
        self.client = client
        self.dictationStreams = DictationStreamDispatcher()
        self.binaryFileReads = BinaryFileReads()
        self.terminals = TerminalsStore(client: client)
        self.scriptTunnels = ScriptTunnelStore(client: client)
        self.hostUsage = HostUsageStore(client: client)
        self.connectedClients = ConnectedClientsStore(client: client)
        self.pluginCatalog = PluginCatalog(client: client)
        self.agentControl = AgentControlStore(client: client)
        self.schedules = SchedulesStore(client: client)
        let hostSettings = HostSettingsStore(client: client)
        self.hostSettings = hostSettings
        self.pluginInstall = PluginInstallStore(client: client, hostSettings: hostSettings)
        self.tailscale = TailscaleStore(client: client)
        self.pluginLogs = PluginLogsStore(client: client)
        self.workspaceDirectory = WorkspaceDirectory(client: client, connection: connectionGate)
        self.gitExtras = GitExtrasStore(client: client)
        self.setupObservation = WorkspaceSetupObservationStore(client: client)
        self.ownedEvents = OwnedEventSubscription(client: client)
        self.agentQueue = AgentQueueStore(client: client)
        self.projectConfig = ProjectConfigStore(client: client)
        self.projectIcons = ProjectIconStore(client: client)
        self.agentLifecycle = AgentLifecycleStore(client: client)
        self.attention = AttentionCenter()
        self.labels = WorkspaceLabelsStore(client: client)
        self.fileUploader = ConversationUpload(client: client)
        self.fileUploader.isRelayConnection = (client as? DaemonConnection)?.endpoint.relay != nil
        self.projectSetupProbe = ProjectSetupProbe(client: client)
        self.importSession = ImportSessionStore(client: client)
        self.forgeSearch = ForgeSearchStore(client: client)
        self.voiceSettings = VoiceSettingsStore(client: client, hostSettings: hostSettings)
        self.agentSkills = AgentSkillsStore(client: client, connection: connectionGate)
        self.voiceSession = VoiceModeSession(client: client)
        self.labels.workspaceDirectory = self.workspaceDirectory
    }

    /// Starts the event and state loops, then loads the agent list with a live subscription.
    /// Call once. Safe to call while the connection is still settling.
    public func start() async {
        guard !isStarted else { return }
        isStarted = true

        let client = self.client
        stateTask = Task { [weak self] in
            for await state in client.states {
                guard let self else { return }
                await self.handle(state: state)
            }
        }
        eventTask = Task { [weak self] in
            for await event in client.events {
                guard let self else { return }
                await self.handle(event: event)
            }
        }

        await refreshAgents()
    }

    /// The store for one agent's conversation. Same instance for the same id while it is open.
    /// Opening subscribes the session to that agent's live stream.
    public func conversation(for agentId: String) -> ConversationStore {
        touchConversation(agentId)
        if let existing = conversations[agentId] { return existing }

        let store = ConversationStore(agentId: agentId, client: client)
        if let snapshot = agents.first(where: { $0.id == agentId }) {
            store.applyAgent(snapshot)
        }
        store.update(serverInfo: serverInfo)
        conversations[agentId] = store
        timelineCoalescers[agentId] = TimelineCommitCoalescer(store: store)
        evictIdleConversations()
        sendSubscription()

        // The host queue is hydrated beside the timeline; on a daemon without the feature this
        // sends nothing.
        Task { await agentQueue.activate(agentId: agentId) }
        Task { await store.load() }
        return store
    }

    // MARK: Conversation retention

    /// How many of the most recently used conversations stay open (store, timeline, live
    /// subscription) beyond the ones that are busy. Every chat ever opened used to stay for the
    /// whole session: its timeline in memory and its stream decoded and applied for as long as the
    /// app ran. A closed one reloads from the daemon like a first open; its draft lives in
    /// `DraftStore`, and a conversation with unsent text is never closed.
    public var retainedConversationLimit = 6

    /// Agent ids in order of use, most recent last. Bounded by the limit plus the busy ones.
    private var conversationUse: [String] = []

    private func touchConversation(_ agentId: String) {
        if conversationUse.last == agentId { return }
        conversationUse.removeAll { $0 == agentId }
        conversationUse.append(agentId)
    }

    /// Closes the conversations nobody needs: not among the most recently used, not the one the
    /// presence heartbeat or the attention center says is on screen, and not busy. Runs when a new
    /// store is created, never on a re-selection.
    private func evictIdleConversations() {
        guard conversations.count > retainedConversationLimit else { return }
        var keep = Set(conversationUse.suffix(retainedConversationLimit))
        if let focused = hostSettings.focusedAgentId { keep.insert(focused) }
        if let focused = attention.focusedAgentId { keep.insert(focused) }
        for (agentId, store) in conversations
        where !keep.contains(agentId) && !Self.isBusy(store) {
            timelineCoalescers[agentId]?.flush()
            conversationUse.removeAll { $0 == agentId }
            closeConversation(agentId, resubscribe: false)
        }
        // Ids of conversations that were closed by the caller no longer count as recent.
        conversationUse.removeAll { conversations[$0] == nil && !keep.contains($0) }
    }

    /// Work a closed store would lose: a running turn, a question waiting for the user, text not
    /// yet sent, a send whose answer is pending or unknown, an upload.
    private static func isBusy(_ store: ConversationStore) -> Bool {
        store.isRunning || !store.pendingPermissions.isEmpty
            || !store.draft.isEmpty || store.sendOutcomeUnknown
            || store.uploads.isUploading
            || store.timeline.rows.reversed().prefix(16).contains(where: \.isPending)
    }

    /// The checkout store for one open workspace. Same instance for the same id while it is open.
    /// Creating it loads git status, the PR badge and the working diff.
    public func checkout(for workspace: WorkspaceDescriptor) -> CheckoutStore {
        if let existing = checkouts[workspace.id] {
            existing.update(workspace: workspace)
            return existing
        }
        let store = CheckoutStore(
            workspace: workspace, client: client, binaryFileReads: binaryFileReads,
            connection: connectionGate)
        store.update(serverInfo: serverInfo)
        checkouts[workspace.id] = store
        Task { await store.load() }
        return store
    }

    /// The checkout store for a workspace if one is already open, without creating or loading one.
    /// Safe to call while a view is drawing.
    public func existingCheckout(_ workspaceId: String) -> CheckoutStore? {
        checkouts[workspaceId]
    }

    /// Call when the checkout screen goes away. Releases its diff subscription.
    public func closeCheckout(_ workspaceId: String) async {
        await gitExtras.close(workspaceId)
        guard let store = checkouts.removeValue(forKey: workspaceId) else { return }
        await store.close()
    }

    /// Call when the conversation screen goes away. Unsubscribes its stream; the store is dropped.
    public func closeConversation(_ agentId: String) {
        closeConversation(agentId, resubscribe: true)
    }

    private func closeConversation(_ agentId: String, resubscribe: Bool) {
        timelineCoalescers.removeValue(forKey: agentId)
        agentQueue.deactivate(agentId: agentId)
        guard conversations.removeValue(forKey: agentId) != nil else { return }
        if resubscribe { sendSubscription() }
    }

    /// Stops a running agent's turn for a menu outside its conversation (the sidebar's
    /// `Stop agent`), without opening a `ConversationStore` just to send one request. Returns the
    /// daemon's error text, or nil when the turn was canceled.
    public func cancelAgentTurn(_ agentId: String) async -> String? {
        do {
            let response = try await client.send(CancelAgentRequest(agentId: agentId))
            return response.error
        } catch {
            return errorText(error)
        }
    }

    /// Re-fetches the agent list (pull to refresh).
    ///
    /// Pages to the end the way upstream's directory sync does
    /// (`directory-sync/index.ts:701-745`): `scope: "active"` so archived rows cannot crowd
    /// active ones off a page, newest first, `subscribe` on the first page only, and the next
    /// cursor followed while the host says there is one.
    public func refreshAgents() async {
        var entries: [FetchAgentsRequest.Response.Entry] = []
        var firstPageSubscriptionId: String?
        var cursor: String?
        var seenCursors: Set<String> = []
        // Gated the way upstream gates it: only a host with background workspaces is asked for
        // their agents, so an older daemon never sees the field.
        let includeBackground = serverInfo?.hasFeature("backgroundWorkspaces") == true
        do {
            while true {
                let page = FetchAgentsRequest.Page(
                    limit: FetchAgentsRequest.maxPageLimit, cursor: cursor)
                let response = try await client.send(
                    FetchAgentsRequest(
                        page: page,
                        subscribe: cursor == nil,
                        scope: "active",
                        includeBackground: includeBackground ? true : nil,
                        sort: [.updatedAtDescending]))
                if cursor == nil { firstPageSubscriptionId = response.subscriptionId }
                entries.append(contentsOf: response.entries)
                // A host that answers with no page info, no next cursor, a cursor we already
                // read, or a cursor with `hasMore` false has no further page.
                guard let next = response.pageInfo?.cursorForNextPage,
                    seenCursors.insert(next).inserted
                else { break }
                cursor = next
            }
            guard !Task.isCancelled else { return }

            let previousSubscriptionId = agentsSubscriptionId
            agentsSubscriptionId = firstPageSubscriptionId
            // A modern socket creates a new owned subscription per subscribe; an old one would
            // keep delivering the same agent updates. Release it after the new snapshot lands.
            if serverInfo?.supportsOwnedSubscriptions == true, let previousSubscriptionId,
                previousSubscriptionId != agentsSubscriptionId
            {
                await client.releaseOwnedSubscription(previousSubscriptionId)
            }

            // `scope: "active"` already excludes archived rows on a modern host; the filter keeps
            // an old host's list honest.
            setAgents(sortedAgents(entries.filter { $0.agent.archivedAt == nil }.map(\.agent)))
            hasLoadedAgents = true

            var placements: [String: ProjectPlacement] = [:]
            for entry in entries {
                if let project = entry.project { placements[entry.agent.id] = project }
            }
            projects = placements
            agentsError = nil
        } catch {
            agentsError = errorText(error)
            // The subscribe we just opened will never be used; the previous one stays live.
            if let firstPageSubscriptionId, firstPageSubscriptionId != agentsSubscriptionId,
                serverInfo?.supportsOwnedSubscriptions == true
            {
                await client.releaseOwnedSubscription(firstPageSubscriptionId)
            }
        }
    }

    // MARK: State loop

    private func handle(state: ConnectionState) async {
        // A reconnect is answered before its catch-up finishes. Announce that catch-up before the
        // connection changes, so the standing toast only changes its words at the hand-off instead
        // of blinking out for a frame; the resync clears it once the catch-up is done. With no open
        // conversation there is nothing to update, so the status stays absent.
        if case .connected = state {
            isResyncing = sawReconnect && !conversations.isEmpty
        } else {
            isResyncing = false
        }
        connection = state
        connectionGate.update(state)
        if case .connected = state {
            dictationStreams.connectionChanged(isConnected: true)
        } else {
            dictationStreams.connectionChanged(isConnected: false)
        }
        tailscale.handle(connection: state)
        await terminals.handle(connection: state)
        switch state {
        case .connected(let info):
            serverInfo = info
            scriptTunnels.update(serverInfo: info)
            attention.updateServerID(info.serverId)
            agentControl.serverInfoChanged(info)
            schedules.serverInfoChanged(info)
            hostSettings.serverInfoChanged(info)
            tailscale.serverInfoChanged(info)
            voiceSettings.serverInfoChanged(info)
            agentSkills.serverInfoChanged(info)
            voiceSession.serverInfoChanged(info)
            importSession.serverInfoChanged(info)
            forgeSearch.serverInfoChanged(info)
            hostUsage.update(serverInfo: info)
            connectedClients.update(serverInfo: info)
            pluginCatalog.update(serverInfo: info)
            pluginInstall.update(serverInfo: info)
            pluginLogs.update(serverInfo: info)
            workspaceDirectory.update(serverInfo: info)
            setupObservation.update(serverInfo: info)
            projectIcons.update(serverInfo: info)
            gitExtras.update(serverInfo: info)
            labels.update(serverInfo: info)
            ownedEvents.update(serverInfo: info)
            agentQueue.serverInfoChanged(info)
            for store in checkouts.values { store.update(serverInfo: info) }
            for store in conversations.values { store.update(serverInfo: info) }
            // The daemon drops every subscription with the previous socket: always re-subscribe.
            // Advisory only, so it never delays the directory, labels or a resync.
            Task { await ownedEvents.connected() }
            Task { await voiceSession.handle(connection: state) }
            if sawReconnect {
                sawReconnect = false
                await resync()
            } else {
                await workspaceDirectory.reload()
                await labels.load()
                // A Skills page mounted while the host was still connecting asked for a status
                // before the capability was known; load it now that `server_info` is here.
                await agentSkills.reloadAfterReconnect()
                // A conversation can be opened before the first `server_info` (a restored chat);
                // subscribe it now that the feature flags are known.
                await agentQueue.resubscribe()
            }
        case .reconnecting:
            sawReconnect = true
            ownedEvents.disconnected()
            connectedClients.disconnected()
            voiceSettings.stopModelPolling()
            await voiceSession.handle(connection: state)
            agentsSubscriptionId = nil
            timelineSubscriptionId = nil
        case .idle, .connecting:
            scriptTunnels.update(serverInfo: nil)
            ownedEvents.disconnected()
            connectedClients.disconnected()
            voiceSettings.stopModelPolling()
            await voiceSession.handle(connection: state)
            agentsSubscriptionId = nil
            timelineSubscriptionId = nil
        case .failed:
            // A later `reconnectNow()` can bring the socket back: that connect must resync.
            sawReconnect = true
            ownedEvents.disconnected()
            connectedClients.disconnected()
            voiceSettings.stopModelPolling()
            await voiceSession.handle(connection: state)
            agentsSubscriptionId = nil
            timelineSubscriptionId = nil
        }
    }

    /// A reconnect means the daemon forgot our subscriptions and may have moved on without us.
    private func resync() async {
        sendSubscription()
        await refreshAgents()
        let stores = Array(conversations.values)
        for store in stores {
            await store.catchUp()
            await store.reloadSubagents()
            await store.reloadBackgroundWork()
        }
        // The daemon dropped the queue subscriptions with the socket. Catch each open agent up
        // from its cursor (or a fresh snapshot when the epoch moved).
        await agentQueue.resubscribe()
        // "Updating messages" describes the transcript catch-up. The directory, labels and git
        // reloads below are not messages, so the status ends with the catch-up it names.
        isResyncing = false
        workspaceDirectory.prepareForReconnect()
        await workspaceDirectory.reload()
        labels.prepareForReconnect()
        await labels.load()
        await setupObservation.resubscribe()
        await agentSkills.reloadAfterReconnect()
        let openCheckouts = Array(checkouts.values)
        for store in openCheckouts {
            await store.resubscribe()
        }
        await gitExtras.resubscribe()
    }

    // MARK: Event loop

    private func handle(event: DaemonEvent) async {
        switch event {
        case .agentStream(let payload):
            // Legacy daemons deliver attention as an `attention_required` stream event, with the
            // per-client notification plan attached to the event. Capture it even when no
            // conversation for this agent is open — that is the whole point of a notification.
            if let attention = payload.attention {
                let workspaceId = agents.first { $0.id == payload.agentId }?.workspaceId
                self.attention.receive(
                    agentId: payload.agentId, workspaceId: workspaceId, attention: attention)
            }
            voiceSession.handle(agentStream: payload)
            guard let store = conversations[payload.agentId] else { return }
            if case .timeline = payload.event {
                // Coalesced: consecutive deltas are merged and committed once per display
                // frame. Non-timeline events (turn lifecycle, permissions, usage) are
                // stateful and always applied immediately.
                timelineCoalescers[payload.agentId]?.enqueue(payload)
            } else {
                // A lifecycle event is a barrier: commit buffered deltas first so the turn's
                // final text is in place before the turn completes or a permission appears.
                timelineCoalescers[payload.agentId]?.flush()
                await store.handleStream(payload)
            }

        case .agentUpdate(let update):
            apply(update)

        case .timelineReplacement(let agentId, _):
            guard let store = conversations[agentId] else { return }
            await store.reloadTail()

        case .unhandled(let messageType, let raw):
            terminals.handle(messageType: messageType, raw: raw)
            agentQueue.handle(messageType: messageType, raw: raw)
            agentControl.handle(messageType: messageType, raw: raw, conversations: conversations)
            hostSettings.handle(messageType: messageType, raw: raw)
            pluginInstall.handle(messageType: messageType, raw: raw)
            setupObservation.handle(messageType: messageType, raw: raw)
            handleConversationUpdate(messageType: messageType, raw: raw)
            await handleUnhandled(messageType: messageType, raw: raw)

        case .binaryFrame(let data):
            // File reads: keyed by request id, assembled off the main actor. Only file-transfer
            // frames (0x10…0x12) take the hop; terminal output keeps its synchronous route.
            if let opcode = data.first, (0x10...0x12).contains(opcode) {
                await binaryFileReads.handle(binaryFrame: data)
            }
            terminals.handle(binaryFrame: data)
            gitExtras.handle(binaryFrame: data)
        }
    }

    /// One shared decoder per pushed payload type. `JSONDecoder` is safe for repeated sequential
    /// use on the main actor, and decoding once here is what stops every open conversation from
    /// decoding the same bytes again.
    private static let subagentUpdateDecoder = JSONDecoder()
    private static let backgroundWorkUpdateDecoder = JSONDecoder()

    /// `agent.provider_subagents.update` and `agent.background_work.update` name their parent
    /// agent, so they are decoded once and handed to that conversation only. A payload with no
    /// parent id falls back to offering it to every open conversation, as before.
    private func handleConversationUpdate(messageType: String, raw: Data) {
        switch messageType {
        case ConversationSubagents.messageType:
            guard
                let update = try? Self.subagentUpdateDecoder.decode(
                    SessionPayloadEnvelope<ProviderSubagentUpdate>.self, from: raw
                ).payload
            else { return }
            guard let parentAgentId = Self.parentAgentId(of: update) else {
                for store in conversations.values {
                    store.handleSubagentUpdate(messageType: messageType, raw: raw)
                }
                return
            }
            conversations[parentAgentId]?.handleSubagentUpdate(update)

        case BackgroundWorkStore.messageType:
            guard
                let update = try? Self.backgroundWorkUpdateDecoder.decode(
                    SessionPayloadEnvelope<BackgroundWorkUpdate>.self, from: raw
                ).payload
            else { return }
            guard !update.agentId.isEmpty else {
                for store in conversations.values {
                    store.handleBackgroundWorkUpdate(messageType: messageType, raw: raw)
                }
                return
            }
            conversations[update.agentId]?.handleBackgroundWorkUpdate(update)

        default:
            break
        }
    }

    /// The parent agent a pushed subagent update belongs to, or nil when the payload names none.
    private static func parentAgentId(of update: ProviderSubagentUpdate) -> String? {
        switch update.kind {
        case .upsert(let subagent):
            return subagent.parentAgentId
        case .remove(let removal):
            return removal.parentAgentId
        case .timeline(let timeline):
            return timeline.parentAgentId
        case .unknown:
            return nil
        }
    }

    /// Newer daemon message types this ticket owns. Decoded here, from `raw`, so PaseoKit's
    /// `DaemonEvent` stays small.
    private func handleUnhandled(messageType: String, raw: Data) async {
        let decoder = JSONDecoder()
        hostUsage.handle(messageType: messageType, raw: raw)
        connectedClients.handle(messageType: messageType, raw: raw)
        gitExtras.handle(messageType: messageType, raw: raw)
        switch messageType {
        case "workspace.label.update":
            if let update = try? decoder.decode(SessionPayloadEnvelope<WorkspaceLabelUpdate>.self, from: raw)
                .payload
            {
                labels.handle(update)
                await labels.resyncIfNeeded()
            }
        case "workspace_update":
            if let update = try? decoder.decode(SessionPayloadEnvelope<WorkspaceUpdate>.self, from: raw).payload {
                workspaceDirectory.apply(update)
            }
        case "project.update":
            if let update = try? decoder.decode(SessionPayloadEnvelope<ProjectUpdate>.self, from: raw).payload {
                workspaceDirectory.apply(update)
            }
        case "checkout_status_update":
            if let update = try? decoder.decode(SessionPayloadEnvelope<CheckoutStatusUpdate>.self, from: raw)
                .payload
            {
                workspaceDirectory.apply(status: update.status)
                for store in checkouts.values { store.handle(update) }
            }
        case "checkout_diff_update":
            if let update = try? decoder.decode(SessionPayloadEnvelope<CheckoutDiff>.self, from: raw).payload {
                for store in checkouts.values { store.handle(update) }
            }
        case "agent_attention_required":
            // A modern socket never receives the attention frame inside `agent_stream`
            // (`session.ts:1457-1463` skips it), so this message is the only delivery. It names
            // no workspace: resolve it from the agent snapshot, which the agents subscription keeps
            // current even with no conversation open.
            if let payload = try? decoder.decode(
                SessionPayloadEnvelope<AgentAttentionRequired>.self, from: raw
            ).payload {
                attention.receive(
                    agentId: payload.agentId,
                    workspaceId: agents.first { $0.id == payload.agentId }?.workspaceId,
                    attention: AgentAttentionDetail(
                        reason: payload.reason,
                        timestamp: payload.timestamp,
                        shouldNotify: payload.shouldNotify,
                        notification: payload.notification))
            }
        case "terminal_attention_required":
            if let payload = try? decoder.decode(
                SessionPayloadEnvelope<TerminalAttentionRequired>.self, from: raw
            ).payload {
                attention.receive(
                    terminal: payload,
                    workspaceId: payload.workspaceId
                        ?? terminals.workspaceId(forTerminal: payload.terminalId))
            }
        case "plugin.notification":
            // Settings → Notifications → Plugins governs delivery at post time. The payload's
            // open target is not decoded: this client has no plugin surfaces to render.
            if let payload = try? decoder.decode(
                SessionPayloadEnvelope<PluginNotification>.self, from: raw
            ).payload {
                attention.receive(plugin: payload)
            }
        case "audio_output":
            if let payload = try? decoder.decode(
                SessionPayloadEnvelope<AudioOutputPayload>.self, from: raw
            ).payload {
                voiceSession.handleAudioOutput(payload)
            }
        case "transcription_result":
            if let payload = try? decoder.decode(
                SessionPayloadEnvelope<TranscriptionResultPayload>.self, from: raw
            ).payload {
                voiceSession.handleTranscription(payload)
            }
        case "voice_input_state":
            if let payload = try? decoder.decode(
                SessionPayloadEnvelope<VoiceInputStatePayload>.self, from: raw
            ).payload {
                voiceSession.handleVoiceInputState(payload)
            }
        case "dictation_stream_ack":
            if let payload = try? decoder.decode(
                SessionPayloadEnvelope<DictationStreamAckPayload>.self, from: raw
            ).payload {
                dictationStreams.dispatch(
                    .ack(dictationId: payload.dictationId, ackSeq: payload.ackSeq))
            }
        case "dictation_stream_finish_accepted":
            if let payload = try? decoder.decode(
                SessionPayloadEnvelope<DictationStreamFinishAcceptedPayload>.self, from: raw
            ).payload {
                dictationStreams.dispatch(
                    .finishAccepted(
                        dictationId: payload.dictationId, timeoutMs: payload.timeoutMs))
            }
        case "dictation_stream_partial":
            if let payload = try? decoder.decode(
                SessionPayloadEnvelope<DictationStreamPartialPayload>.self, from: raw
            ).payload {
                dictationStreams.dispatch(
                    .partial(dictationId: payload.dictationId, text: payload.text))
            }
        case "dictation_stream_final":
            if let payload = try? decoder.decode(
                SessionPayloadEnvelope<DictationStreamFinalPayload>.self, from: raw
            ).payload {
                dictationStreams.dispatch(
                    .final(dictationId: payload.dictationId, text: payload.text))
            }
        case "dictation_stream_error":
            if let payload = try? decoder.decode(
                SessionPayloadEnvelope<DictationStreamErrorPayload>.self, from: raw
            ).payload {
                dictationStreams.dispatch(
                    .error(
                        dictationId: payload.dictationId, error: payload.error,
                        retryable: payload.retryable, reasonCode: payload.reasonCode))
            }
        default:
            break
        }
    }

    private func apply(_ update: AgentUpdate) {
        switch update {
        case .upsert(let agent, let project):
            if let project { projects[agent.id] = project }
            if agent.archivedAt != nil {
                archivedAgentIds.insert(agent.id)
                removeAgent(agent.id)
                return
            }
            archivedAgentIds.remove(agent.id)
            let date = PaseoDate.parse(agent.updatedAt)
            if let index = agents.firstIndex(where: { $0.id == agent.id }) {
                // An identical snapshot is the common case for a live socket chattering about an
                // agent that did not change. Assigning `agents` would notify every observer, so
                // return before touching it. The open conversation already holds this snapshot.
                if agents[index] == agent { return }
                agents.remove(at: index)
            }
            // Re-insert only this agent, in its place in the existing order. No full sort.
            agentDates[agent.id] = date
            agents.insert(agent, at: insertionIndex(for: agent, updatedAt: date))
            refreshAgentCounts()
            conversations[agent.id]?.applyAgent(agent)

        case .remove(let agentId):
            removeAgent(agentId)

        case .unknown:
            break
        }
    }

    /// Drops one agent (an `agent_update` removal or an archive) and keeps the counts in step.
    private func removeAgent(_ agentId: String) {
        projects[agentId] = nil
        agentDates[agentId] = nil
        guard agents.contains(where: { $0.id == agentId }) else { return }
        agents.removeAll { $0.id == agentId }
        refreshAgentCounts()
    }

    /// Recomputes the aggregate counters in one pass over `agents`.
    private func refreshAgentCounts() {
        var running = 0
        var permissions = 0
        var attention = 0
        for agent in agents {
            if agent.status == .running { running += 1 }
            permissions += agent.pendingPermissions.count
            if agent.requiresAttention == true { attention += 1 }
        }
        if runningAgentCount != running { runningAgentCount = running }
        if pendingPermissionCount != permissions { pendingPermissionCount = permissions }
        if attentionCount != attention { attentionCount = attention }
    }

    /// The index `agent` takes in `agents` (which is sorted and does not contain it): binary search
    /// with the same comparator as a full sort. `agentDates` holds every cached date, so the search
    /// never parses.
    private func insertionIndex(for agent: AgentSnapshot, updatedAt date: Date?) -> Int {
        var low = 0
        var high = agents.count
        while low < high {
            let mid = (low + high) / 2
            let other = agents[mid]
            if isNewer(agent, date, than: other, agentDates[other.id] ?? nil) {
                high = mid
            } else {
                low = mid + 1
            }
        }
        return low
    }

    // MARK: Helpers

    /// Sends the complete set of open agent ids, replacing whatever the daemon held before.
    private func sendSubscription() {
        let agentIds = conversations.keys.sorted()
        let client = self.client
        Task {
            guard let response = try? await client.send(
                SetAgentTimelineSubscriptionRequest(agentIds: agentIds)) else { return }
            let replaced = timelineSubscriptionId
            timelineSubscriptionId = response.subscriptionId
            // A modern socket keeps the previous subscription alive until it is released, and
            // each subscription delivers its own copy of every stream. Release the old one
            // after the new snapshot lands so nothing is missed and nothing is duplicated.
            if serverInfo?.supportsOwnedSubscriptions == true, let replaced,
                replaced != timelineSubscriptionId
            {
                await client.releaseOwnedSubscription(replaced)
            }
        }
    }

    /// Newest `updatedAt` first, ties by id. Each timestamp is parsed once, before the sort:
    /// inside the comparator it ran twice per comparison, i.e. ~1,400 parses per update at a
    /// hundred agents (P3). Same order and same tie-break as before. Also refreshes `agentDates`,
    /// which the incremental upsert path relies on.
    private func sortedAgents(_ agents: [AgentSnapshot]) -> [AgentSnapshot] {
        let parsed = agents.map { (agent: $0, date: PaseoDate.parse($0.updatedAt)) }
        let sorted = parsed.sorted { isNewer($0.agent, $0.date, than: $1.agent, $1.date) }
        for entry in parsed { agentDates[entry.agent.id] = entry.date }
        return sorted.map(\.agent)
    }

    /// Assigns a freshly fetched list and keeps the counts and the date cache in step.
    private func setAgents(_ newAgents: [AgentSnapshot]) {
        agents = newAgents
        let ids = Set(newAgents.map(\.id))
        agentDates = agentDates.filter { ids.contains($0.key) }
        refreshAgentCounts()
    }

    private func isNewer(
        _ lhs: AgentSnapshot, _ left: Date?, than rhs: AgentSnapshot, _ right: Date?
    ) -> Bool {
        switch (left, right) {
        case let (left?, right?) where left != right:
            return left > right
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        default:
            return lhs.id < rhs.id
        }
    }
}

/// One agent's conversation: the rows, the turns built from them, and the actions on them.
///
/// IMPLEMENTATION TICKET: docs/tickets/T4-observable-store.md
@MainActor @Observable
public final class ConversationStore: Identifiable {
    public nonisolated let agentId: String
    public nonisolated var id: String { agentId }

    public enum LoadPhase: Sendable, Equatable {
        case loading
        case ready
        case failed(String)
    }

    public private(set) var phase: LoadPhase = .loading
    // M8c: settable inside the module so ConversationFeatures can apply optimistic updates.
    public internal(set) var agent: AgentSnapshot? {
        didSet { if agent?.workspaceId != workspaceId { workspaceId = agent?.workspaceId } }
    }
    /// The workspace the agent lives in, written only when it changes (W1). The shell reads this for the
    /// sidebar and the panel; reading `agent` itself made every agent update (status, activity stamps)
    /// re-run the shell's body and everything it builds.
    public private(set) var workspaceId: String?
    public private(set) var timeline = TimelineState()
    /// `TurnBuilder.turns(from: timeline.rows, activeTurnId: activeTurnId)`, kept in sync.
    public private(set) var turns: [Turn] = []
    /// The agent's current task list (CP43): the latest non-nil todo snapshot carried by a loaded
    /// turn. Upstream keeps one snapshot per agent (`session-store.ts` `agentTasks`); ours rides on
    /// the turn that reported it, so the newest turn with a snapshot is the state. Nil until a turn
    /// reports tasks; an empty snapshot clears it. Written only when it changes, so the composer's
    /// track pill does not re-evaluate on every streamed token.
    public private(set) var currentTasks: [TimelineItem.TodoList.Todo]?
    /// The conversation's media (G12 C15), derived from `turns` on the same funnel:
    /// the sheet reads this, never the turns themselves.
    ///
    /// Built when it is asked for, not when turns change (W1): only the media sheet reads it, and
    /// scanning every assistant message of a long conversation for image, diagram and link blocks ran
    /// on main inside `updateTurns` while the chat opened (and `update` is incremental, so the first
    /// ask pays once and later asks scan only new finished turns). The read of `turns` keeps a sheet
    /// that is open up to date.
    public var mediaIndex: ConversationMediaIndex {
        let current = turns
        mediaIndexStorage.update(turns: current)
        return mediaIndexStorage
    }
    @ObservationIgnored private var mediaIndexStorage = ConversationMediaIndex()
    /// Per-turn usage points in completion order (G13 C16): frozen on the next
    /// turn's start, read by the context sheet's charts. Never reset by
    /// rewinds — spent cost stays spent. Settable inside the module (the M8c
    /// pattern) so `ConversationContext` owns the append rule.
    public internal(set) var turnUsage: [TurnUsagePoint] = []
    /// The still-open turn's collection (G13 C16): updated in place by every
    /// usage figure until the next `turn_started` freezes it.
    public internal(set) var openUsageTurnID: String?
    public internal(set) var openUsageTokens: Int?
    public internal(set) var openUsageCost: Double?
    /// The previous turn's final cumulative figures: the delta baseline. Reset
    /// by a session reset (a drop restarts the baseline instead of going negative).
    public internal(set) var baselineTokens: Int?
    public internal(set) var baselineCost: Double?
    /// The open turn's latest cumulative figures, promoted to the baseline on freeze.
    public internal(set) var openLatestTokens: Int?
    public internal(set) var openLatestCost: Double?
    /// The running turn. Seeded from a fresh agent snapshot, then owned by the `turn_started` /
    /// `turn_completed` / `turn_failed` / `turn_canceled` stream events.
    public private(set) var activeTurnId: String?
    /// Turns the user stopped (`turn_canceled`), by daemon turn id. A stopped turn shows no
    /// "Completed in" text. Upstream: `packages/app/src/timeline/session-stream-reducers.ts:1820`
    /// (a terminal turn event, same as `turn_completed`/`turn_failed`).
    public private(set) var canceledTurnIds: Set<String> = []
    public private(set) var isLoadingOlder = false
    /// Pending permission requests, oldest first. Seeded from the agent snapshot and kept live by
    /// `agent_permission_request`/`agent_permission_resolved` (and the stream's permission events).
    public private(set) var pendingPermissions: [AgentPermissionRequest] = []
    /// The daemon-confirmed permission answers for this agent (card taps and
    /// notification actions alike). Rendered only after confirmation (D8).
    /// Appended only through `recordAnsweredPermission`, once per request id.
    public internal(set) var permissionResolvedLines: [AnsweredPermission] = []

    /// Records a confirmed answer, once per request id. Never removes: a rewind
    /// does not un-spend an answer.
    public func recordAnsweredPermission(_ answered: AnsweredPermission) {
        guard !permissionResolvedLines.contains(where: { $0.id == answered.id }) else { return }
        permissionResolvedLines.append(answered)
    }
    /// The provider's notice from the last accepted change, e.g. "applies next turn". Render as a
    /// toast; `clearNotice()` once shown.
    public internal(set) var lastNotice: AgentProviderNotice?
    /// Last failed send, cancel or agent change, for a transient error banner. Cleared by the next success.
    public internal(set) var actionError: String?
    /// The last send reached the socket but its answer was lost, so the daemon may or may not have
    /// taken the message. The pending row stays until the timeline confirms it; `actionError`
    /// carries the connection text. Upstream: public-docs/sdk/reference.md:259-262 ("Inspect
    /// before retrying a mutation").
    public internal(set) var sendOutcomeUnknown = false
    /// Last failed background fetch (opening the conversation, older pages, catching up after a
    /// gap). Kept apart from `actionError` so a slow or timed-out refresh never appears on the
    /// composer: only the user's own send, cancel or settings change belongs there.
    public private(set) var backgroundError: String?
    /// The composer text. Lives here so it survives navigating away and back.
    public var draft = "" {
        didSet {
            let blank = DraftText.isBlank(draft)
            if blank != draftIsBlank { draftIsBlank = blank }
        }
    }
    /// Whether the draft holds only whitespace. Written only when it flips, so the composer's chrome
    /// (send button, card shape) can read it without re-running on every keystroke.
    public private(set) var draftIsBlank = true
    /// In-conversation search (find bar). Owned here so results survive view churn.
    public let search: ConversationSearch
    /// Provider-managed subagents for this agent's track.
    public let subagents: ConversationSubagents
    /// Every user prompt of the conversation, from the daemon's index (U5 chat outline).
    public let promptOutline: PromptOutline
    public let backgroundWork: BackgroundWorkStore
    /// File uploads for this conversation (`file.upload.request` + binary frames).
    public let uploads: ConversationUpload
    /// In-chat provider switching (daemon v0.18.0): the staged draft for this agent and the
    /// feature gates read from `server_info`. Empty and unused on a 0.17.4 host.
    public let providerSwitch = ProviderSwitchStore()
    /// A host enqueue is unanswered. A second long-press must not queue the same draft again
    /// before the first answer clears it (and before the draft is cleared on acceptance).
    /// Internal because `enqueueOnHost` lives in the `ConversationExtras` extension file.
    @ObservationIgnored var hostEnqueueInFlight = false

    internal let client: (any DaemonClient)?
    private var isCatchingUp = false
    /// Retries already spent on the current gap. Reset as soon as a catch-up page lands.
    @ObservationIgnored private var catchUpAttempts = 0
    /// The pending retry for a failed catch-up, cancelled by the next explicit one.
    @ObservationIgnored private var catchUpRetry: Task<Void, Never>?
    /// Delays before re-asking for the pages a failed catch-up missed: three attempts, doubling
    /// from one second. Upstream leaves gap recovery to the consumer and its data layer retries a
    /// failed read three times with that backoff (TanStack Query defaults; no `retry` override in
    /// `packages/app/src/data/query-client.ts:3-10`), so a lost page is re-asked rather than left
    /// open until the daemon next speaks.
    @ObservationIgnored private static let catchUpRetryDelays: [Duration] = [
        .seconds(1), .seconds(2), .seconds(4),
    ]
    /// Incremental `TurnBuilder`: keeps the last built turns so streaming a token rebuilds only the
    /// newest turn instead of the whole transcript. See `IncrementalTurnBuilder`.
    private let turnBuilder = IncrementalTurnBuilder()
    /// Number of `updateTurns()` commits. Test probe for the coalescing guarantee.
    internal private(set) var turnCommits = 0

    /// True while the agent works. The running turn is its liveness, never the protocol status:
    /// completion comes from `turn_completed`/`turn_failed`/`turn_canceled`
    /// (public-docs/sdk/events.md:103), and upstream resolves the composer's state from the
    /// turn's phase rather than `status` (`packages/app/src/timeline/turn-liveness.ts:60-77`).
    public var isRunning: Bool { activeTurnId != nil }

    init(agentId: String) {
        self.agentId = agentId
        self.client = nil
        self.search = ConversationSearch(agentId: agentId, client: nil)
        self.subagents = ConversationSubagents(agentId: agentId, client: nil)
        self.promptOutline = PromptOutline(agentId: agentId, client: nil)
        self.backgroundWork = BackgroundWorkStore(agentId: agentId, client: nil)
        self.uploads = ConversationUpload(client: nil)
    }

    internal init(agentId: String, client: any DaemonClient) {
        self.agentId = agentId
        self.client = client
        self.search = ConversationSearch(agentId: agentId, client: client)
        self.subagents = ConversationSubagents(agentId: agentId, client: client)
        self.promptOutline = PromptOutline(agentId: agentId, client: client)
        self.backgroundWork = BackgroundWorkStore(agentId: agentId, client: client)
        self.uploads = ConversationUpload(client: client)
        // R18: relay endpoints cap upload chunks (ConversationUpload.chunkSize(relay:)).
        self.uploads.isRelayConnection = (client as? DaemonConnection)?.endpoint.relay != nil
    }

    /// Loads the tail page. Called by `HostSession` when the conversation opens.
    public func load() async {
        guard let client else { return }
        do {
            let page = try await client.send(
                FetchAgentTimelineRequest(agentId: agentId, direction: .tail, limit: 40))
            timeline.applyPage(page)
            if let snapshot = page.agent { applyAgent(snapshot) }
            updateTurns()
            phase = .ready
            backgroundError = nil
            // Opening a conversation is deliberate focus: acknowledge attention on the daemon.
            if agent?.requiresAttention == true { await clearAttention() }
        } catch {
            if timeline.rows.isEmpty {
                phase = .failed(errorText(error))
            } else {
                backgroundError = errorText(error)
            }
        }
    }

    /// Loads one page of older history. No-op while loading or when `!timeline.hasOlder`.
    public func loadOlder() async {
        guard !isLoadingOlder, timeline.hasOlder, let cursor = timeline.startCursor, let client else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let page = try await client.send(
                FetchAgentTimelineRequest(agentId: agentId, direction: .before, cursor: cursor, limit: 40))
            timeline.applyPage(page)
            if let snapshot = page.agent { applyAgent(snapshot) }
            updateTurns()
            backgroundError = nil
        } catch {
            backgroundError = errorText(error)
        }
    }

    /// Sends `text` (trimmed; no-op when empty). Shows it at once as a pending row, then sends
    /// `SendAgentMessageRequest` with a fresh `messageId`. When the agent is running, the plain
    /// call steers (`activeTurnBehavior: "steer"`); pass `behavior: "interrupt"` to interrupt the
    /// turn instead (the wire also supports `"steer"`). Clears `draft` when `text == draft`.
    public func send(_ text: String, behavior: String? = nil) async {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let client else { return }

        let clientId = UUID().uuidString
        // A staged provider switch turns this send into `agent.provider.switch.request`; the
        // plain path below is the fallback when no different provider is staged.
        if await sendStagedProviderSwitch(
            text: trimmed, images: [], attachments: [], clientId: clientId,
            restoringDraftOnFailure: true) != nil
        {
            return
        }
        timeline.addPendingUserMessage(text: trimmed, clientMessageId: clientId, timestamp: Self.nowTimestamp())
        updateTurns()
        if trimmed == draft.trimmingCharacters(in: .whitespacesAndNewlines) {
            draft = ""
        }

        let request = SendAgentMessageRequest(
            agentId: agentId,
            text: trimmed,
            messageId: clientId,
            activeTurnBehavior: behavior ?? (isRunning ? "steer" : nil))
        do {
            // `initiate` returns once the frame is on the socket; `value()` waits for the answer.
            // Split so a written frame whose answer was lost is not mistaken for nothing sent.
            let initiated = try await client.initiate(
                request, timeout: SendAgentMessageRequest.timeout)
            do {
                let response = try await initiated.value()
                if response.accepted {
                    actionError = nil
                } else {
                    rollBackSend(
                        clientId: clientId, text: trimmed,
                        error: response.error ?? "The daemon rejected the message.")
                }
            } catch {
                if (error as? ConnectionError)?.outcomeUnknown == true {
                    markSendOutcomeUnknown(error: error)
                } else {
                    rollBackSend(clientId: clientId, text: trimmed, error: errorText(error))
                }
            }
        } catch {
            // The frame never reached the socket: a clean failure.
            rollBackSend(clientId: clientId, text: trimmed, error: errorText(error))
        }
    }

    /// Sends a prompt through a staged provider switch. Returns nil when no switch is staged (the
    /// caller then uses `send_agent_message`), true when the daemon accepted it, and false when it
    /// was staged but rejected or failed (both rows are rolled back).
    ///
    /// The optimistic rows are the switch marker and the user bubble, in that order. Acceptance
    /// applies the returned snapshot and clears the staged draft; rejection rolls both rows back
    /// but keeps the draft so the user can retry, matching upstream `dispatchComposerAgentMessage`.
    internal func sendStagedProviderSwitch(
        text trimmed: String, images: [ImageAttachment], attachments: [AgentAttachment],
        clientId: String, restoringDraftOnFailure: Bool
    ) async -> Bool? {
        guard let staged = providerSwitch.effective(for: agentId, liveProvider: agent?.provider),
            let client
        else { return nil }
        // A switch can only be queued behind a running turn with `features.agentMessageQueue`;
        // without it the picker is disabled mid-turn and a stale draft waits for the turn's end.
        guard !isRunning || providerSwitch.supportsQueuedSwitch else {
            actionError = "The provider can change once this turn finishes."
            return false
        }

        let fromProvider = agent?.provider ?? staged.provider
        let fromModel = agent?.model
        timeline.addPendingProviderSwitch(
            fromProvider: fromProvider, toProvider: staged.provider,
            fromModel: fromModel, toModel: staged.model,
            clientMessageId: clientId, timestamp: Self.nowTimestamp())
        timeline.addPendingUserMessage(
            text: trimmed, clientMessageId: clientId, timestamp: Self.nowTimestamp())
        updateTurns()
        if !trimmed.isEmpty, trimmed == draft.trimmingCharacters(in: .whitespacesAndNewlines) {
            draft = ""
        }

        // A running turn takes the switch only when it is queued; without the field the daemon
        // refuses it (`Cannot switch provider while agent is running`). The guard above keeps this
        // nil unless `features.agentMessageQueue` is present.
        let request = AgentProviderSwitchRequest(
            agentId: agentId, provider: staged.provider, text: trimmed, messageId: clientId,
            model: staged.model, modeId: staged.modeId,
            thinkingOptionId: staged.thinkingOptionId, providerOptions: staged.providerOptions,
            images: images.isEmpty ? nil : images, attachments: attachments,
            activeTurnBehavior: isRunning ? "queue" : nil)

        do {
            let initiated = try await client.initiate(request, timeout: .seconds(30))
            do {
                let response = try await initiated.value()
                if response.accepted {
                    actionError = nil
                    if response.deliveryStatus == "queued" {
                        // The daemon holds the switch until the running turn ends: nothing has
                        // committed, so settle only the sent draft (a newer choice stays staged)
                        // and forward no settings to the provider that is still live.
                        providerSwitch.settle(staged, for: agentId)
                        return true
                    }
                    if let snapshot = response.agent { applyAgent(snapshot) }
                    // Settle the sent draft and forward any settings the user edited while the
                    // switch was in flight to the provider that just became live.
                    await applyEditedProviderSettings(
                        sent: staged, liveProvider: response.agent?.provider ?? staged.provider)
                    return true
                }
                // The switch can commit and still fail to start its first turn; the daemon then
                // answers `accepted: false` WITH the committed agent snapshot (upstream applies
                // `error.agent`). Apply it, so the local agent names the live provider and the
                // stale draft stops being effective, then roll the optimistic rows back.
                if let snapshot = response.agent { applyAgent(snapshot) }
                // The draft stays staged so the next send retries the same switch.
                rollBackSend(
                    clientId: clientId, text: trimmed,
                    error: response.error ?? "The daemon rejected the provider switch.",
                    restoringDraft: restoringDraftOnFailure)
            } catch {
                if (error as? ConnectionError)?.outcomeUnknown == true {
                    // The daemon may have taken the switch: keep the marker and bubble pending
                    // and report success to the composer so its sent images are not discarded.
                    markSendOutcomeUnknown(error: error)
                    return true
                }
                rollBackSend(
                    clientId: clientId, text: trimmed, error: errorText(error),
                    restoringDraft: restoringDraftOnFailure)
            }
        } catch {
            rollBackSend(
                clientId: clientId, text: trimmed, error: errorText(error),
                restoringDraft: restoringDraftOnFailure)
        }
        return false
    }

    /// Applies settings the user edited after the switch was sent to the provider that just
    /// became live, using `expectedProvider` so an edit cannot land on a different provider.
    /// Upstream `settleCommittedProviderSwitch`; best effort, because the switch already
    /// committed. Settles the remaining draft whether or not an apply was needed.
    private func applyEditedProviderSettings(
        sent: StagedProviderSwitch, liveProvider: String
    ) async {
        guard let bundle = providerSwitch.settleCommitted(
                sent, for: agentId, liveProvider: liveProvider),
            let client
        else { return }
        do {
            let response = try await client.send(
                AgentConfigApplyRequest(
                    agentId: agentId, config: bundle, expectedProvider: liveProvider))
            if let error = response.error ?? (response.accepted ? nil : "The daemon rejected the change.") {
                actionError = error
            }
        } catch {
            actionError = errorText(error)
        }
    }

    /// Stops the running turn (`CancelAgentRequest`).
    public func cancel() async {
        guard let client else { return }
        do {
            let response = try await client.send(CancelAgentRequest(agentId: agentId))
            if let error = response.error {
                actionError = error
            } else {
                actionError = nil
            }
        } catch {
            actionError = errorText(error)
        }
    }

    // MARK: Permissions

    /// Answers one pending request and waits for the daemon to confirm it. The card disappears
    /// when the daemon reports the resolution (`agent_permission_resolved`), never optimistically,
    /// so an answer that did not land keeps it visible and says so via `actionError`.
    ///
    /// Upstream answers with `respondToPermissionAndWait` (`packages/app/src/agent-stream/view.tsx:1552`):
    /// the daemon echoes `agent_permission_resolved` correlated by the permission request id, and a
    /// failure surfaces instead of vanishing (15 s timeout, `packages/client/src/daemon-client.ts:6724`).
    ///
    /// Returns whether the daemon confirmed the answer. A card keeps that outcome for its own
    /// retry state instead of reading `actionError`, which another action may have replaced.
    @discardableResult
    public func respond(to requestId: String, with response: AgentPermissionResponse) async -> Bool {
        guard let client else { return false }
        var request = RespondToAgentPermissionRequest(
            agentId: agentId, permissionRequestId: requestId, response: response)
        // The permission request id is the correlation id: it is what the daemon echoes back and
        // what `DaemonConnection` matches its pending request on.
        request.requestId = requestId
        do {
            _ = try await client.send(request, timeout: .seconds(15))
            removePermission(requestId: requestId)
            actionError = nil
            return true
        } catch {
            actionError = errorText(error)
            return false
        }
    }

    // MARK: Agent settings

    /// Switches the agent's approval mode. A provider may stage the change for the next turn and
    /// say so in `lastNotice`. Optimistic: the snapshot changes before the round trip and rolls
    /// back on rejection. Returns whether the daemon accepted it.
    @discardableResult
    public func setMode(_ modeId: String) async -> Bool {
        await perform(
            SetAgentModeRequest(
                agentId: agentId, modeId: modeId,
                expectedProvider: providerSwitch.expectedProvider(liveProvider: agent?.provider)),
            change: .mode(modeId))
    }

    /// Sets, or with `nil` clears, the model override. Optimistic, like `setMode`.
    @discardableResult
    public func setModel(_ modelId: String?) async -> Bool {
        await perform(
            SetAgentModelRequest(
                agentId: agentId, modelId: modelId,
                expectedProvider: providerSwitch.expectedProvider(liveProvider: agent?.provider)),
            change: .model(modelId))
    }

    /// Sets, or with `nil` clears, the thinking level. Optimistic, like `setMode`.
    @discardableResult
    public func setThinking(_ thinkingOptionId: String?) async -> Bool {
        await perform(
            SetAgentThinkingRequest(
                agentId: agentId, thinkingOptionId: thinkingOptionId,
                expectedProvider: providerSwitch.expectedProvider(liveProvider: agent?.provider)),
            change: .thinking(thinkingOptionId))
    }

    /// Renames the agent. Empty or whitespace-only names are ignored.
    public func rename(to title: String) async {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        await perform(UpdateAgentRequest(agentId: agentId, name: trimmed), change: .rename(trimmed))
    }

    /// Archives (soft-deletes) the agent. `HostSession` drops it from the list on the resulting
    /// `agent_update`.
    public func archive() async {
        guard let client else { return }
        do {
            let response = try await client.send(ArchiveAgentRequest(agentId: agentId))
            agent?.archivedAt = response.archivedAt
            actionError = nil
        } catch {
            actionError = errorText(error)
        }
    }

    /// Clears the unread badge on the daemon. Failures are ignored: attention is advisory and a
    /// stale badge must never block opening a conversation.
    public func clearAttention() async {
        guard let client else { return }
        guard let response = try? await client.send(ClearAgentAttentionRequest(agentId: agentId)) else {
            return
        }
        if let snapshot = response.agents.first(where: { $0.id == agentId }) {
            applyAgent(snapshot)
        } else if var snapshot = agent {
            snapshot.requiresAttention = false
            snapshot.attentionReason = nil
            agent = snapshot
        }
    }

    /// Dismisses `lastNotice` once the UI has shown it.
    public func clearNotice() { lastNotice = nil }

    // MARK: HostSession handoff

    /// Takes an agent snapshot from `HostSession` and follows its running turn.
    ///
    /// A snapshot seeds the conversation before the stream resumes, but it must not overtake a
    /// newer record: upstream accepts a directory update only when its `updatedAt` is at least the
    /// stored one's and keeps the stored snapshot otherwise
    /// (`packages/app/src/utils/agent-directory-update-policy.ts:11-15`). A timeline page
    /// serialized before the daemon wrote the turn therefore cannot clear a running turn, and
    /// completion stays event-driven (`public-docs/sdk/events.md:103`). A stale snapshot still
    /// carries newer usage, so that one field is merged.
    internal func applyAgent(_ snapshot: AgentSnapshot) {
        if let stored = agent,
            let storedDate = PaseoDate.parse(stored.updatedAt),
            let incomingDate = PaseoDate.parse(snapshot.updatedAt),
            incomingDate < storedDate
        {
            if let usage = snapshot.lastUsage, usage != stored.lastUsage {
                agent?.lastUsage = usage
            }
            return
        }
        agent = snapshot
        pendingPermissions = snapshot.permissionRequests
        setActiveTurn(snapshot.activeTurn?.turnId)
    }

    /// Adds a live permission request unless it is already showing.
    internal func addPermission(_ request: AgentPermissionRequest) {
        guard !pendingPermissions.contains(where: { $0.id == request.id }) else { return }
        pendingPermissions.append(request)
    }

    /// Removes a resolved request, whoever answered it.
    internal func removePermission(requestId: String) {
        pendingPermissions.removeAll { $0.id == requestId }
    }

    /// Applies one live `agent_stream` payload routed by `HostSession`.
    internal func handleStream(_ payload: AgentStreamPayload) async {
        guard payload.agentId == agentId else { return }
        switch payload.event {
        case .turnStarted(let turnId):
            setActiveTurn(turnId)
            freezeOpenUsage()
            openUsageTurnID = turnId

        case .turnCompleted(let turnId, let usage, let metrics):
            // Stamp before the phase flips: the footer anchor is already in the timeline because
            // `HostSession` flushes buffered deltas before a lifecycle event, so one turn rebuild
            // picks up both the finished phase and the stats.
            let stamped = timeline.stampTurnMetrics(metrics ?? [], turnId: turnId)
            let wasActive = activeTurnId
            setActiveTurn(nil)
            if stamped, wasActive == nil { updateTurns() }
            if let usage {
                applyContextWindow(usage)
                recordTurnUsage(turnId: turnId, provider: agent?.provider, usage: usage)
            }

        case .usageUpdated(let eventProvider, let usage, let turnId):
            if let usage {
                applyContextWindow(usage)
                recordTurnUsage(
                    turnId: turnId, provider: eventProvider ?? agent?.provider, usage: usage)
            }

        case .turnCanceled(let turnId, _):
            // Upstream: `packages/app/src/timeline/session-stream-reducers.ts:1820`.
            if let turnId { canceledTurnIds.insert(turnId) }
            setActiveTurn(nil)

        case .turnFailed:
            setActiveTurn(nil)

        case .permissionRequested(let raw):
            if let request = try? raw.decoded(as: AgentPermissionRequest.self) {
                addPermission(request)
            }

        case .permissionResolved(let requestId):
            removePermission(requestId: requestId)

        case .timeline:
            switch applyTimelineDeltas([payload]) {
            case .applied, .unchanged:
                break
            case .gap:
                await catchUp()
            case .epochChanged:
                await load()
            }

        default:
            break
        }
    }

    /// The outcome of applying a batch of live timeline deltas.
    internal enum TimelineBatchResult: Sendable {
        /// At least one delta applied; the turns were committed once.
        case applied
        /// Nothing applied (every delta was a duplicate or ignored).
        case unchanged
        /// A delta was missed; the store must catch up from the daemon.
        case gap
        /// The epoch changed; the store must reload the tail.
        case epochChanged
    }

    /// Applies consecutive live timeline deltas in one batch and commits the turns once.
    /// Payloads after a gap or an epoch change are left unapplied: the catch-up fetch covers
    /// them, and applying them against a stale `nextSeq` would only report more gaps.
    internal func applyTimelineDeltas(_ payloads: [AgentStreamPayload]) -> TimelineBatchResult {
        var appliedAny = false
        var failure: TimelineBatchResult = .unchanged
        for payload in payloads {
            guard payload.agentId == agentId, case .timeline = payload.event else { continue }
            switch timeline.applyStream(payload) {
            case .applied:
                appliedAny = true
            case .gap:
                failure = .gap
            case .epochChanged:
                failure = .epochChanged
            case .duplicate, .ignored:
                continue
            }
            if failure != .unchanged { break }
        }
        guard appliedAny else { return failure }
        updateTurns()
        return failure == .unchanged ? .applied : failure
    }

    /// The daemon rebuilt this timeline: drop local rows and fetch the tail again.
    internal func reloadTail() async {
        timeline = TimelineState()
        updateTurns()
        await load()
    }

    /// Fetches everything after the last known seq. Repeats while the daemon reports newer rows.
    internal func catchUp() async {
        catchUpRetry?.cancel()
        catchUpRetry = nil
        guard !isCatchingUp, let client else { return }
        isCatchingUp = true
        defer { isCatchingUp = false }

        guard var cursor = timeline.endCursor else {
            await load()
            return
        }

        while true {
            do {
                let page = try await client.send(
                    FetchAgentTimelineRequest(agentId: agentId, direction: .after, cursor: cursor, limit: 0))
                timeline.applyPage(page)
                if let snapshot = page.agent { applyAgent(snapshot) }
                updateTurns()
                backgroundError = nil
                catchUpAttempts = 0
                guard page.hasNewer else { return }
                guard let next = timeline.endCursor, next != cursor else { return }
                cursor = next
            } catch {
                backgroundError = errorText(error)
                scheduleCatchUpRetry()
                return
            }
        }
    }

    /// Re-asks for the missed pages after a failure. A live delta that opens the gap again, a
    /// reconnect or a reload starts the sequence over.
    private func scheduleCatchUpRetry() {
        guard catchUpAttempts < Self.catchUpRetryDelays.count else { return }
        let delay = Self.catchUpRetryDelays[catchUpAttempts]
        catchUpAttempts += 1
        catchUpRetry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            self.catchUpRetry = nil
            await self.catchUp()
        }
    }

    // MARK: Internals

    private enum AgentChange {
        case mode(String)
        case model(String?)
        case thinking(String?)
        case rename(String)
    }

    /// Applies one agent setting optimistically, then confirms it with the daemon. The value is
    /// visible before the round trip, so a picker can close on the tap and still show the pick;
    /// a rejection or a failed send restores the snapshot it replaced. Mirrors
    /// `ConversationFeatures.setFeature`. Returns whether the daemon accepted the change.
    @discardableResult
    private func perform<R: PaseoRequest>(_ request: R, change: AgentChange) async -> Bool
    where R.Response == AgentActionResponse {
        guard let client, var snapshot = agent else { return false }
        let before = snapshot
        apply(change, to: &snapshot)
        agent = snapshot
        do {
            let response = try await client.send(request)
            if let error = response.error {
                agent = before
                actionError = error
                return false
            }
            guard response.accepted else {
                agent = before
                actionError = "The daemon rejected the change."
                return false
            }
            actionError = nil
            lastNotice = response.notice
            return true
        } catch {
            agent = before
            actionError = errorText(error)
            return false
        }
    }

    private func apply(_ change: AgentChange, to snapshot: inout AgentSnapshot) {
        switch change {
        case .mode(let modeId):
            snapshot.currentModeId = modeId
        case .model(let modelId):
            snapshot.model = modelId
        case .thinking(let optionId):
            snapshot.thinkingOptionId = optionId
            snapshot.effectiveThinkingOptionId = optionId
        case .rename(let title):
            snapshot.title = title
        }
    }

    /// Withdraws a send the daemon refused or that failed, and reports the error. Normally the
    /// text goes back into an empty draft so it is not lost; a caller that restores the message
    /// itself (the composer queue's "send now") passes `restoringDraft: false` so it is not
    /// restored twice.
    internal func rollBackSend(
        clientId: String, text: String, error: String, restoringDraft: Bool = true
    ) {
        timeline.removePendingProviderSwitch(clientMessageId: clientId)
        timeline.removePendingUserMessage(clientMessageId: clientId)
        updateTurns()
        if restoringDraft, draft.isEmpty { draft = text }
        actionError = error
    }

    /// The frame was written but no answer came back: the daemon may have taken the message. The
    /// optimistic row stays in its pending style (never removed: deleting it invites a resend that
    /// would duplicate the prompt) and the timeline settles it when the daemon echoes it.
    /// Upstream: public-docs/sdk/reference.md:259-262.
    private func markSendOutcomeUnknown(error: Error) {
        sendOutcomeUnknown = true
        actionError = errorText(error)
    }

    private func setActiveTurn(_ turnId: String?) {
        guard activeTurnId != turnId else { return }
        activeTurnId = turnId
        updateTurns()
    }

    private func updateTurns() {
        turnCommits += 1
        // A pending send that the timeline has now confirmed is no longer outcome-unknown.
        if sendOutcomeUnknown, !timeline.rows.contains(where: \.isPending) {
            sendOutcomeUnknown = false
        }
        turns = turnBuilder.turns(from: timeline.rows, activeTurnId: activeTurnId)
        let latestTasks = Self.latestTasks(in: turns)
        if latestTasks != currentTasks { currentTasks = latestTasks }
        // The chat outline is stale whenever the newest prompt moves (a turn started, a page
        // arrived, the timeline was replaced). Upstream's `latestPromptSeq` effect.
        promptOutline.timelineChanged(epoch: timeline.epoch, latestPromptSeq: latestPromptSeq)
    }

    /// The agent's current task list: the newest loaded turn carrying a todo snapshot. Turns
    /// without one are skipped (a plan-only turn has a `todoState` but no `todos`), while an empty
    /// snapshot is a real answer and clears the list. Upstream `latestTasksFromStream` +
    /// `updateAgentTasks` (`session-store.ts`) pick the same snapshot.
    nonisolated static func latestTasks(in turns: [Turn]) -> [TimelineItem.TodoList.Todo]? {
        for turn in turns.reversed() {
            if let todos = turn.todoState?.todos { return todos }
        }
        return nil
    }

    /// The newest prompt row on the wire, cached by `TimelineState` so this is O(1).
    /// Pending sends are not in the daemon's index yet.
    private var latestPromptSeq: Int? { timeline.latestPromptSeq }

    /// Upstream `planTimelinePromptJump` (`app/src/timeline/timeline-sync-plan.ts:77-88`): a
    /// bounded window starting half a page above the prompt, merged outside the loaded range.
    public nonisolated static func promptJumpCursor(
        epoch: String, seq: Int, pageSize: Int = 40
    ) -> TimelineCursor {
        TimelineCursor(epoch: epoch, seq: seq + pageSize / 2 + 1)
    }

    /// The view id of the prompt's own row when its window is loaded. The chat transcript tags
    /// every row `row:<seqEnd>` (`ChatTurns`), which works for a prompt inside a running turn too.
    public func promptRowId(forPromptSeq seq: Int) -> String? {
        guard let row = timeline.rows.first(where: { row in
            guard !row.isPending, case .userMessage = row.item else { return false }
            return row.seqStart == seq
        }) else { return nil }
        return "row:\(row.seqEnd)"
    }

    /// Jumps to a prompt without paging history in: a loaded prompt returns its row directly; an
    /// unloaded one fetches just the window around it (upstream `jumpToPrompt`,
    /// `use-chat-outline.ts:235-266`) and returns the row once merged. Nil when it failed.
    @discardableResult
    public func jump(toPromptSeq seq: Int) async -> String? {
        if let rowId = promptRowId(forPromptSeq: seq) { return rowId }
        guard await loadTimelineWindow(aroundSeq: seq) else { return nil }
        return promptRowId(forPromptSeq: seq)
    }

    /// Fetches the bounded window around `seq` and merges it outside the loaded range (upstream
    /// `planTimelinePromptJump`, used by the outline jump and by chat find's `load(epoch, seq)`,
    /// `chat-find/index.web.tsx:81-87`). False when there is no connection or the fetch failed.
    @discardableResult
    public func loadTimelineWindow(aroundSeq seq: Int) async -> Bool {
        guard let client, let epoch = timeline.epoch else { return false }
        var request = FetchAgentTimelineRequest(
            agentId: agentId, direction: .before,
            cursor: Self.promptJumpCursor(epoch: epoch, seq: seq), limit: 40)
        // The window is usually outside the contiguous range; the daemon must merge, not continue.
        request.mergeWindow = true
        do {
            let page = try await client.send(request)
            if let message = page.error {
                backgroundError = message
                return false
            }
            timeline.applyPage(page)
            if let snapshot = page.agent { applyAgent(snapshot) }
            updateTurns()
            backgroundError = nil
            return true
        } catch {
            backgroundError = conversationErrorText(error)
            return false
        }
    }

    /// Optimistic bubble for a send performed by a feature extension.
    internal func showPendingSend(text: String, clientId: String, timestamp: String) {
        timeline.addPendingUserMessage(text: text, clientMessageId: clientId, timestamp: timestamp)
        updateTurns()
    }

    internal func markSendAccepted() { actionError = nil }

    internal static func nowTimestamp() -> String {
        Date.now.ISO8601Format(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

/// Coalesces consecutive `.timeline` stream payloads for one agent so the observable
/// transcript commits at most once per display frame.
///
/// The first payload after an idle window commits immediately (leading edge), so the first
/// token of a turn is not delayed. Payloads that arrive while the frame timer is pending are
/// buffered and committed together when it fires (trailing edge / ceiling). Nothing is dropped:
/// every payload is applied when the buffer flushes, so the store always holds the full text.
@MainActor
internal final class TimelineCommitCoalescer {
    /// The store to commit. Applying a batch is synchronous; only a gap or an epoch change
    /// needs a follow-up task.
    private let store: ConversationStore
    /// The coalescing window: one display frame at 60 Hz.
    private let frameInterval: Duration
    private var pending: [AgentStreamPayload] = []
    private var timer: Task<Void, Never>?
    private var lastFlushAt: ContinuousClock.Instant?

    internal init(store: ConversationStore, frameInterval: Duration = .milliseconds(16)) {
        self.store = store
        self.frameInterval = frameInterval
    }

    /// Buffers one live delta. Commits synchronously when the stream has been idle for a frame.
    internal func enqueue(_ payload: AgentStreamPayload) {
        pending.append(payload)
        guard timer == nil else { return }

        let elapsed = lastFlushAt.map { ContinuousClock.now - $0 } ?? frameInterval
        if elapsed >= frameInterval {
            flush()
        }
        arm()
    }

    /// Commits everything buffered now. Used by the frame timer and by tests.
    internal func flush() {
        guard !pending.isEmpty else { return }
        timer?.cancel()
        timer = nil
        let payloads = pending
        pending = []
        lastFlushAt = ContinuousClock.now
        let signpost = PaseoSignpost.log.beginInterval("stream commit")
        defer { PaseoSignpost.log.endInterval("stream commit", signpost) }
        switch store.applyTimelineDeltas(payloads) {
        case .applied, .unchanged:
            break
        case .gap:
            Task { await store.catchUp() }
        case .epochChanged:
            Task { await store.load() }
        }
    }

    private func arm() {
        // A `flush()` from outside cancels the timer. A cancelled sleep must end the task, not fall
        // through: it would otherwise drop the handle of a newer timer and flush a second time.
        let interval = frameInterval
        timer = Task { [weak self] in
            do { try await Task.sleep(for: interval) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.timer = nil
            self.flush()
            if !self.pending.isEmpty {
                self.arm()
            }
        }
    }
}

/// One readable line for an error, for `agentsError` / `actionError`.
private func errorText(_ error: Error) -> String {
    if let error = error as? LocalizedError, let description = error.errorDescription {
        return description
    }
    return String(describing: error)
}
