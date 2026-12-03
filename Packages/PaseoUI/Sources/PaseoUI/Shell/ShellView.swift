#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One-shot signal from the shell into the composer to take keyboard focus. A Binding so the
/// composer can reset it after consuming. Internal so the composer can see it.
extension EnvironmentValues {
    @Entry var composerFocusRequested: Binding<Bool> = .constant(false)
    /// Asks this window's panel to show Changes and slides it in. Scene-local: two windows may
    /// show the same workspace, and one window's review pill must not retab the other's panel.
    /// Main-actor typed: it mutates the shell's scene state.
    @Entry var openWorkspaceChanges: (@MainActor () -> Void)?
}
/// The app after connecting: a drawer of workspaces and their agents on the left, the selected
/// agent's conversation in the middle, and the workspace panel pushed over both from the right
/// edge. The three surfaces are `UIView`s inside one UIKit container (`ShellContainer`), which
/// owns the drag, the settle and the material; this view owns the routing and builds the three
/// SwiftUI roots (R5 §1, §4).
public struct ShellView: View {
    let session: HostSession
    var onDisconnect: () -> Void
    /// A notification tap waiting to be routed. The app owns the value; the shell consumes it
    /// once the conversation selection exists (including after a cold launch).
    @Binding private var notificationTarget: AttentionTarget?
    /// A `paseo://` navigation link waiting to be routed (M20). Same one-shot contract as
    /// `notificationTarget`: `RootView` hands it over, the shell routes it and clears it.
    @Binding private var deepLinkTarget: DeepLink?

    @State private var selectedAgentId: String?
    @State private var conversation: ConversationStore?
    /// The draft session (UX-SPEC §3): shown while no agent is selected and after every "New
    /// session" entry point. One slot, like one draft tab.
    @State private var draft: DraftSession?
    /// True when the draft was opened from an entry point rather than by the idle shell, so a
    /// late agent list never yanks it away from someone who is typing.
    @State private var draftOpenedByUser = false
    /// A navigation asked for while a New Agent draft with content was on screen: it runs
    /// after the "Discard this draft?" confirmation, and is dropped on Keep editing.
    @State private var pendingDraftLeave: PendingDraftLeave?
    @State private var showsDiscardDraftPrompt = false
    /// A terminal to open the panel on, from a notification tap; cleared when the panel closes.
    @State private var panelTerminalId: String?
    /// A page the panel should show (the chat's diff track opens Changes). Scene-local, one
    /// shot: the panel clears it after applying it.
    @State private var panelPageRequest: WorkspacePanel.Page?
    /// A `?open=file:` workspace link waiting for the panel; a fresh request each time.
    @State private var panelFileRequest: WorkspacePanelFileRequest?
    /// The screen a `paseo://` link asked for. Presented from the shell rather than the sidebar
    /// so a cold launch can open it before the drawer has ever been on screen.
    @State private var deepLinkSheet: DeepLinkSheet?
    /// Set by a deep link's `open-project` route; the sidebar presents its Add project sheet.
    @State private var addProjectRequested = false
    @State private var composerFocusRequested = false
    /// The keyboard-shortcuts sheet (⇧⌘H, and the Help page).
    @State private var showShortcuts = false
    /// The archive flow the shell's ⇧⌘⌫ uses: the same risk check, undo or confirmation the
    /// sidebar row and the panel offer (`WorkspaceArchiveActions`).
    @State private var workspaceArchive = WorkspaceArchiveActions()
    /// The drawer bridge. A class held by `@State`: the container moves the surfaces, so nothing
    /// here changes while a finger is down.
    @State private var drawer = ShellDrawer()
    @State private var toastCenter = ToastCenter()
    /// False until the first `onAppear` has picked the agent or created the draft: the first
    /// frame is the launch skeleton, never a home greeting that is then replaced (E2 §3.3).
    @State private var homeSettled = false
    /// Bumped when "mention in chat" lands; drives the confirmation haptic.
    @State private var mentionCount = 0
    /// The panel's "Mention in chat", one object for the shell's lifetime (handler set at startup).
    @State private var mentionAction = ChatMentionAction()
    /// A workspace-recovery sheet, opened by a workspace link to a workspace the hydrated
    /// directory no longer lists.
    @State private var recoveryTarget: WorkspaceRecoveryTarget?
    /// A workspace link that arrived before the directory hydrated: missing-or-not needs the
    /// loaded list, so the link is replayed when it lands.
    @State private var pendingWorkspaceLink: PendingWorkspaceLink?

    /// One sheet a `paseo://` link asked for. Context rides along so the sheet opens scoped:
    /// New workspace's project and name, the workspace whose setup was linked.
    private enum DeepLinkSheet: Identifiable {
        case schedules
        case sessions
        /// `hostSection`: a legacy `/h/<id>/settings` link lands on the host's settings page,
        /// as upstream's compat redirect does, not on the roots.
        case settings(hostSection: Bool)
        case newWorkspace(projectID: String?, name: String?)
        case setup(workspaceId: String)

        var id: String {
            switch self {
            case .schedules: "schedules"
            case .sessions: "sessions"
            case .settings(let hostSection): "settings.\(hostSection)"
            case .newWorkspace(let projectID, let name): "new.\(projectID ?? "").\(name ?? "")"
            case .setup(let workspaceId): "setup.\(workspaceId)"
            }
        }
    }

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.codeSizeStep) private var codeSizeStep
    @Environment(\.pureBlack) private var pureBlack
    @Environment(\.themeChoice) private var themeChoice
    @Environment(\.accent) private var accent
    @Environment(\.hostSwitch) private var hostSwitch
    @Environment(\.hostFleet) private var hostFleet
    @Environment(\.notificationActions) private var notificationActions

    public init(
        session: HostSession, onDisconnect: @escaping () -> Void,
        notificationTarget: Binding<AttentionTarget?> = .constant(nil),
        deepLinkTarget: Binding<DeepLink?> = .constant(nil)
    ) {
        self.session = session
        self.onDisconnect = onDisconnect
        _notificationTarget = notificationTarget
        _deepLinkTarget = deepLinkTarget
    }

    public var body: some View {
        let _ = PaseoPerf.body("Shell")
        let _ = PaseoPerf.why(Self.self)
        ShellContainer(
            drawer: drawer, rootsKey: rootsKey, sidebar: sidebar, main: main, panel: panel)
            .ignoresSafeArea()
            // The terminal's full screen hides the status bar. The flag lives in this modifier,
            // so toggling it re-evaluates the modifier alone and not the shell's body.
            .modifier(ShellStatusBarHiding(drawer: drawer))
            // Inside `toastHost` so the shared archive flow can show its undo/error toast. The
            // same confirmations the sidebar row menu and the panel use, so a ⇧⌘⌫ never archives
            // a worktree with uncommitted work without saying so.
            .workspaceArchiveDialogs(workspaceArchive, session: session)
            .toastHost(toastCenter)
            .sheet(isPresented: $showShortcuts) {
                KeyboardShortcutsSheet()
            }
            .sheet(item: $deepLinkSheet) { sheet in
                // Sheets presented from the shell (not from a root) must be given the same
                // environment the roots apply, or their toast/drawer actions are silently inert.
                deepLinkSheetContent(sheet)
                    .environment(\.toast, toastCenter)
                    .environment(\.shellDrawer, drawer)
            }
            .background {
                ShellSessionWatcher(
                    session: session,
                    onAgentsChange: adoptAgents,
                    onDirectoryLoaded: directoryLoaded)
                ConnectionStatusToast(session: session, toast: toastCenter)
                if PaseoPerf.enabled {
                    ShellPerfProbes(session: session, conversation: conversation)
                }
            }
            .onAppear(perform: shellDidAppear)
            .onDisappear {
                session.hostSettings.stopPresence()
                session.attention.setFocusedAgent(nil)
            }
            .onChange(of: selectedAgentId) { _, id in
                session.hostSettings.updateFocus(id)
                session.attention.setFocusedAgent(scenePhase == .active ? id : nil)
            }
            .onChange(of: scenePhase) { _, phase in
                session.hostSettings.updateVisibility(phase == .active)
                session.attention.setFocusedAgent(phase == .active ? selectedAgentId : nil)
                // The screen it reopens on is the one that was on screen when the app left.
                if phase == .background { rememberScreen() }
            }
            .onChange(of: notificationTarget) { _, _ in
                handleNotificationTarget()
            }
            .onChange(of: draft?.workspaceId) { _, _ in
                // Moving the draft to another workspace changes the screen to reopen.
                rememberScreen()
            }
            .onChange(of: deepLinkTarget) { _, _ in
                handleDeepLinkTarget()
            }
            .paseoFeedback(.light, trigger: mentionCount)
            .sheet(item: $recoveryTarget) { target in
                WorkspaceRecoverySheet(session: session, workspaceId: target.workspaceId) {
                    // The restored workspace is back in the directory; the sidebar is where it
                    // lives, since its agents stay archived until unarchived one by one.
                    drawer.open(.sidebar)
                }
                // A second recovery link while the sheet is up must not reuse the first
                // workspace's store; the id rebuilds the sheet for the new target.
                .id(target.workspaceId)
            }
            .confirmationDialog(
                "Discard this draft?",
                isPresented: $showsDiscardDraftPrompt,
                titleVisibility: .visible
            ) {
                Button("Discard", role: .destructive) { discardDraftAndContinue() }
                Button("Keep editing", role: .cancel) {}
            } message: {
                Text("Its text and attachments will be lost.")
            }
            .onChange(of: showsDiscardDraftPrompt) { _, presented in
                // A system dismissal (outside tap) is Keep editing: the navigation is dropped.
                if !presented { pendingDraftLeave = nil }
            }
    }

    /// The shell's startup wiring, in the order it needs: presence and attention first, then the
    /// screen to restore, then whatever a notification or link asked for. `homeSettled` goes last,
    /// so the launch skeleton stays up until the home is decided.
    private func shellDidAppear() {
        drawer.onNewSession = { openNewSession(workspaceId: nil) }
        drawer.onFocusComposer = { focusComposer() }
        drawer.onShowShortcuts = { showShortcuts = true }
        drawer.onArchiveWorkspace = { archiveCurrentWorkspace() }
        drawer.onPinWorkspace = { togglePinCurrentWorkspace() }
        mentionAction.perform = { mentionInChat($0) }
        session.hostSettings.startPresence(
            focusedAgentId: selectedAgentId, appVisible: scenePhase == .active)
        session.attention.setFocusedAgent(scenePhase == .active ? selectedAgentId : nil)
        // Drafts left behind by an older build that dropped a New Agent tab without
        // finalising its record are abandoned once at launch (dc66f296da).
        DraftStore.shared.sweepOrphanedDrafts()
        restoreStartupScreen()
        ComposerWarmup.scheduleOnce()
        handleNotificationTarget()
        handleDeepLinkTarget()
        homeSettled = true
    }

    // MARK: Roots

    /// A root as the container hosts it: the environment SwiftUI set outside the shell is not
    /// inherited by a `UIHostingController`, so every value the subtrees read is re-applied here
    /// (R5 §1).
    private func root<Content: View>(_ content: Content) -> AnyView {
        AnyView(
            content
                .environment(\.shellDrawer, drawer)
                .environment(\.toast, toastCenter)
                .environment(\.hostSwitch, hostSwitch)
                .environment(\.hostFleet, hostFleet)
                .environment(\.codeSizeStep, codeSizeStep)
                .environment(\.pureBlack, pureBlack)
                .environment(\.themeChoice, themeChoice)
                // Same reason as `pureBlack`: a hosting controller built inside the shell does
                // not inherit the app's SwiftUI environment, so the accent must be re-applied to
                // every subtree or the bridged trait would write its default (E2 §2.2).
                .environment(\.accent, accent)
                .environment(\.notificationActions, notificationActions)
                .dynamicTypeSize(dynamicTypeSize)
                .foregroundStyle(Palette.ink)
                .tint(Palette.ink)
        )
    }

    /// Everything the three roots are built from that can differ between two passes of this body.
    /// The container assigns new roots only when this changes (W1): the body also runs when an
    /// environment value or a binding counts as changed, which re-assigned all three hosting controllers' roots and re-ran the whole sidebar,
    /// the chat screen and the composer at the first keyboard focus (about 220 ms in Release). The
    /// closures the roots capture act on `@State` storage and stable objects, so an unchanged key
    /// means the old roots are still right.
    private var rootsKey: ShellRootsKey {
        ShellRootsKey(
            session: ObjectIdentifier(session), selectedAgentId: selectedAgentId,
            conversation: conversation.map { ObjectIdentifier($0) },
            draft: draft.map { ObjectIdentifier($0) }, homeSettled: homeSettled,
            panelTerminalId: panelTerminalId, panelFileRequest: panelFileRequest,
            workspaceId: currentWorkspaceId,
            directoryLoaded: session.workspaceDirectory.hasLoaded,
            directoryFailed: session.workspaceDirectory.error != nil,
            dynamicTypeSize: dynamicTypeSize, reduceMotion: reduceMotion,
            codeSizeStep: codeSizeStep, pureBlack: pureBlack, themeChoice: themeChoice,
            accent: accent,
            hostSwitch: hostSwitch.map { ObjectIdentifier($0) })
    }

    /// Asks this window's panel for Changes, then slides it in. Scene-local: another window
    /// showing the same workspace keeps its own tab. Used by the chat's diff track and the
    /// composer's review pill (through `\.openWorkspaceChanges`), draft or conversation alike.
    private func showWorkspaceChanges() {
        panelPageRequest = .changes
        drawer.open(.panel)
    }

    /// Reveal in Files from a chat file link (cb5bcb5a60): the Files page opens on the folder
    /// that holds the path. The page reads the saved location on its next mount, so write the
    /// folder stack before asking the panel for the Files page. Highlighting the revealed row is
    /// a follow-up in the Files view (lane 2, `WorkspaceFilesView`); the acceptance covers
    /// opening the folder, not the highlight.
    private func revealWorkspaceFile(_ path: String) {
        guard let workspaceId = currentWorkspaceId else { return }
        let folder = WorkspaceFileFormat.containingDirectory(path)
        var parts: [String] = []
        var stack: [String] = []
        for part in folder.split(separator: "/") where part != "." && part != ".." {
            parts.append(String(part))
            stack.append(parts.joined(separator: "/"))
        }
        WorkspaceFilesLocation.setStack(stack, openFile: nil, in: workspaceId)
        panelPageRequest = .files
        drawer.open(.panel)
    }

    private var sidebar: AnyView {
        root(
            PaseoSidebar(
                session: session,
                selectedAgentId: selectedAgentId,
                onSelectAgent: { select($0) },
                onRecoverWorkspace: { presentWorkspaceRecovery($0) },
                onNewSession: { openNewSession(workspaceId: $0) },
                onNewAgent: { openNewAgent(workspace: $0) },
                onOpenWorkspaceTerminal: { workspaceId, terminalId in
                    // A terminal launch created this workspace and its terminal: route the
                    // existing workspace-intent path so the panel shows that terminal (and the
                    // agent-less workspace opens its draft alongside it).
                    applyWorkspaceIntent(workspaceId, intent: .terminal(terminalId))
                },
                currentWorkspaceId: currentWorkspaceId,
                onDisconnect: onDisconnect,
                onTogglePanel: { drawer.toggle(.panel) },
                addProjectRequest: $addProjectRequested))
    }

    private var main: AnyView {
        root(
            VStack(spacing: 0) {
                if let conversation {
                    ClaudeChatView(
                        session: session,
                        store: conversation,
                        onOpenSidebar: { drawer.toggle(.sidebar) },
                        onOpenPanel: { drawer.open(.panel) },
                        onOpenChanges: {
                            // Ask this window's panel for Changes, then slide it in. Scene-local:
                            // another window showing the same workspace keeps its own tab.
                            showWorkspaceChanges()
                        },
                        onRevealInFiles: { path in revealWorkspaceFile(path) },
                        onNewAgent: { prompt in openNewAgent(prompt: prompt) },
                        onForkAgent: { agentId in select(agentId) },
                        onOpenAgent: { agentId in select(agentId) },
                        onReplaceAgentWithDraft: { agent in
                            replaceConversationWithDraft(from: agent)
                        }
                    )
                    .id(conversation.agentId)
                } else if let draft {
                    DraftChatView(
                        session: session,
                        draft: draft,
                        onOpenSidebar: { drawer.toggle(.sidebar) },
                        onOpenPanel: { drawer.open(.panel) },
                        onAddProject: {
                            addProjectRequested = true
                            drawer.open(.sidebar)
                        },
                        onSelectAgent: { agentId in select(agentId) },
                        onSubmit: { submission in submitDraft(submission) }
                    )
                    // The draft's own id is the view's identity: focus and attachment tray never
                    // leak from one draft to another, and a restored draft keeps its identity.
                    .id(draft.draftId)
                } else if !homeSettled
                    || (!session.workspaceDirectory.hasLoaded
                        && session.workspaceDirectory.error == nil)
                {
                    // Still deciding between a chat and a draft: the launch frame stays up. A
                    // home greeting must never appear and then be replaced by the same greeting
                    // on the very next frame (E2 §3.3).
                    LaunchSkeleton()
                } else {
                    EmptyMain(session: session, onOpenSidebar: { drawer.toggle(.sidebar) })
                }
            }
            .environment(\.composerFocusRequested, $composerFocusRequested)
            // "Add to chat" from the panel lands here: the composer consumes the request and
            // adds the workspace-file pill to its own tray (conversation or draft).
            .environment(\.chatMentionAction, mentionAction)
            // The review pill (conversation or draft) opens Changes in this window's panel.
            .environment(\.openWorkspaceChanges, showWorkspaceChanges))
    }

    private var panel: AnyView {
        root(
            PanelRoot(
                session: session,
                workspaceId: currentWorkspaceId,
                currentAgentId: selectedAgentId,
                initialTerminalId: panelTerminalId,
                pageRequest: $panelPageRequest,
                fileRequest: panelFileRequest,
                onFileRequestConsumed: { panelFileRequest = nil },
                onSelectAgent: { id in
                    select(id)
                    drawer.close()
                },
                onNewAgent: { workspace in
                    openNewAgent(workspace: workspace)
                    drawer.close()
                },
                mentionInChat: mentionAction
            )
            // Per-workspace identity: the panel's tab is stored per workspace, and a workspace
            // switch must load that workspace's own remembered tab. Closing and reopening the
            // same workspace keeps the identity, so the tab and scroll position survive.
            .id(currentWorkspaceId ?? "none"))
    }

    /// Both the panel and "mention in chat" follow the workspace on screen, conversation or
    /// draft (audit C #1).
    private var currentWorkspaceId: String? {
        conversation?.workspaceId ?? draft?.workspaceId
    }

    // MARK: Mention in chat

    /// Appends `@relative/path ` to the open conversation's draft (space-separated), or to the
    /// draft session when that is what is on screen; closes the panel and focuses the composer.
    private func mentionInChat(_ relPath: String) {
        let mention = "@\(relPath) "
        if let store = conversation {
            store.draft = appending(mention, to: store.draft)
        } else if let draft {
            draft.text = appending(mention, to: draft.text)
        }
        drawer.close()
        composerFocusRequested = true
        mentionCount += 1
    }

    private func appending(_ mention: String, to text: String) -> String {
        if text.isEmpty { return mention }
        if text.hasSuffix(" ") || text.hasSuffix("\n") { return text + mention }
        return text + " " + mention
    }

    // MARK: Keyboard

    /// ⌘L: make the composer the surface on screen and focus it. The focus itself is the
    /// environment's one-shot request, which the mounted composer consumes and resets.
    private func focusComposer() {
        drawer.close()
        composerFocusRequested = true
    }

    /// The workspace the screen is showing: the conversation's, or the draft's (`currentWorkspaceId`).
    private func currentWorkspace() -> WorkspaceDescriptor? {
        guard let id = currentWorkspaceId else { return nil }
        return session.workspaceDirectory.workspace(id: id)
    }

    /// ⇧⌘⌫: archive whatever workspace is on screen, through the same flow as the row menu.
    private func archiveCurrentWorkspace() {
        guard let workspace = currentWorkspace() else { return }
        workspaceArchive.request(workspace, session: session, toast: toastCenter)
    }

    /// ⇧⌘P: pin or unpin whatever workspace is on screen.
    private func togglePinCurrentWorkspace() {
        guard let workspace = currentWorkspace(),
            session.workspaceDirectory.supportsWorkspacePinning
        else { return }
        let directory = session.workspaceDirectory
        Task {
            let pinned = await directory.setPinned(workspace.id, !workspace.isPinned)
            if !pinned {
                toastCenter.show(directory.actionError ?? "Couldn't change the pin.")
            }
        }
    }

    // MARK: Reactions

    /// The agent list changed (an agent was archived, or one arrived while the shell was idle).
    /// Runs outside `body`, so the shell never observes the list itself (R5 §4.1).
    private func adoptAgents() {
        let agents = session.agents
        if let selectedAgentId {
            if !agents.contains(where: { $0.id == selectedAgentId }) {
                conversation = nil
                self.selectedAgentId = nil
                if let first = agents.first { select(first.id, closeDrawer: false) }
            }
        } else if let first = agents.first, !draftOpenedByUser, draftIsUntouched {
            // An empty shell adopts the newest agent; a draft someone opened — or has already
            // typed into — stays.
            select(first.id, closeDrawer: false)
        }
        showDefaultDraftIfIdle()
        // The agent list also carries the workspace a conversation lives in; the screen record
        // learns it as soon as it is known.
        rememberScreen()
    }

    // MARK: Selection

    /// Routes a notification tap through the same selection path the sidebar uses. Agent targets
    /// ignore their workspace hint (the agent can move); terminal targets pick the newest agent
    /// in the terminal's workspace and open the workspace panel.
    private func handleNotificationTarget() {
        guard let target = notificationTarget else { return }
        notificationTarget = nil
        // Agent and terminal ids are only unique within a daemon. A tap for another live host's
        // target makes that host primary first, keeping the target pending so the new shell
        // routes it there; selecting it on this host could open a different agent entirely.
        if routeNotificationTargetToItsHost(target) { return }
        drawer.close()
        switch target.kind {
        case .agent:
            guard let agentId = target.agentId else { return }
            // The agent can move, so its live workspace wins over the notification's hint; the
            // hint still serves a cold target whose agent has not joined the list yet.
            let workspaceId =
                session.agents.first(where: { $0.id == agentId })?.workspaceId
                ?? target.workspaceId
            if let workspaceId, session.workspaceDirectory.hasLoaded,
                session.workspaceDirectory.workspace(id: workspaceId) == nil
            {
                // The workspace is archived or gone: inspect recovery instead of dead-ending on
                // an agent the missing workspace can no longer show.
                presentWorkspaceRecovery(workspaceId)
                return
            }
            select(agentId)
        case .terminal:
            let workspaceId =
                target.workspaceId
                ?? target.terminalId.flatMap { session.terminals.workspaceId(forTerminal: $0) }
            guard let workspaceId,
                let agent = session.agents.first(where: { $0.workspaceId == workspaceId })
            else { return }
            panelTerminalId = target.terminalId
            select(agent.id)
            drawer.open(.panel)
        case .plugin:
            // Plugin notifications are delivered, but this client never renders plugin-provided
            // UI, so a tap only dismisses (the drawer is already closed above).
            return
        }
    }

    /// Switches primary to the notification's own live host and returns true, leaving the target
    /// pending for that host's shell. Only a host the fleet already has live is switched: a saved
    /// host that is not connected falls back to the current shell rather than re-trying a failed
    /// connect from `shellDidAppear`.
    private func routeNotificationTargetToItsHost(_ target: AttentionTarget) -> Bool {
        guard let serverID = target.serverID, !serverID.isEmpty,
            serverID != session.serverInfo?.serverId,
            let fleet = hostFleet, let hostSwitch,
            let host = fleet.hosts.first(where: {
                ($0.serverID ?? fleet.session(for: $0.id)?.serverInfo?.serverId) == serverID
            }),
            fleet.session(for: host.id) != nil,
            host.id != fleet.primaryHostID
        else { return false }
        notificationTarget = target
        hostSwitch.switchTo(host.id)
        return true
    }

    /// Routes one `paseo://` navigation link through the same selection path the sidebar uses.
    /// Agent links select the agent (its conversation loads the snapshot, so a stale list entry
    /// is not required). Workspace links pick the workspace's newest agent; a terminal intent
    /// also opens the workspace panel on that terminal, exactly like a terminal notification tap.
    /// A workspace link whose workspace the hydrated directory no longer lists inspects recovery
    /// before it dead-ends, when it carries an agent open target.
    /// `open-project` opens the sidebar's Add project sheet; host root keeps the current agent.
    private func handleDeepLinkTarget() {
        guard let link = deepLinkTarget else { return }
        deepLinkTarget = nil

        switch link {
        case .agent(_, let agentId):
            drawer.close()
            select(agentId)
        case .workspace(_, let workspaceId, let open):
            openWorkspace(workspaceId, intent: open)
        case .host:
            drawer.close()
            if selectedAgentId == nil, let first = session.agents.first { select(first.id) }
        case .openProject:
            addProjectRequested = true
            drawer.open(.sidebar)
        case .newAgent(_, let workspaceID):
            // The intent's draft: create it in the workspace (or the most recent
            // one) and focus its composer through the existing focus request —
            // the draft's `ComposerView` consumes and resets it. Creation stays
            // user-driven: the intent never sends.
            drawer.close()
            openNewSession(workspaceId: workspaceID)
            composerFocusRequested = true
        case .schedules:
            drawer.close()
            deepLinkSheet = .schedules
        case .sessions:
            drawer.close()
            deepLinkSheet = .sessions
        case .settings(let serverID):
            drawer.close()
            deepLinkSheet = .settings(hostSection: serverID != nil)
        case .newWorkspace(_, let projectID, let name):
            drawer.close()
            deepLinkSheet = .newWorkspace(projectID: projectID, name: name)
        case .welcome, .offer, .unsupported:
            // Welcome is RootView's onboarding; offers and unsupported routes never reach here.
            break
        }
    }

    /// Presents the recovery sheet for a linked workspace the directory no longer lists. Only the
    /// agent-open intent inspects upstream; the other intents fall back to the sidebar first.
    private func presentWorkspaceRecovery(_ workspaceId: String) {
        guard recoveryTarget?.workspaceId != workspaceId else { return }
        recoveryTarget = WorkspaceRecoveryTarget(workspaceId: workspaceId)
    }
    /// A workspace route's one-shot `?open=` intent (upstream `getOpenIntentTarget`): `agent`
    /// selects, `draft` starts that draft, `terminal` opens the panel's Terminal, `file` its
    /// Files page on a path, `setup` the setup sheet. A workspace with no agent gets a draft so
    /// the panel has a workspace to show; a plain workspace link keeps opening the sidebar.
    private func openWorkspace(_ workspaceId: String, intent: WorkspaceOpenIntent?) {
        drawer.close()
        // Every intent below acts on the workspace descriptor, which the directory supplies. A
        // link that arrives while it is still loading is replayed once it has loaded instead of
        // creating a workspace-less draft (cold launch is the common deep-link case). If the
        // load has already failed, apply the link anyway rather than deferring it indefinitely.
        if intent != nil, !session.workspaceDirectory.hasLoaded,
            session.workspaceDirectory.error == nil
        {
            pendingWorkspaceLink = PendingWorkspaceLink(workspaceId: workspaceId, open: intent)
            return
        }
        applyWorkspaceIntent(workspaceId, intent: intent)
    }

    private func applyWorkspaceIntent(_ workspaceId: String, intent: WorkspaceOpenIntent?) {
        // Also reached from the deferred replay, where the link arrived while the drawer was
        // still free to be opened by the user.
        drawer.close()
        // A workspace missing from the loaded directory is archived or gone. An agent-open link
        // asks the host whether the workspace can be recovered before the link dead-ends; the
        // other intents have nothing live to act on, so the sidebar is the way back.
        if session.workspaceDirectory.workspace(id: workspaceId) == nil {
            if case .agent = intent {
                presentWorkspaceRecovery(workspaceId)
            } else {
                drawer.open(.sidebar)
            }
            return
        }
        switch intent {
        case .some(.agent(let agentId)):
            select(agentId)
            return
        case .some(.draft(let draftId)):
            // Upstream treats the literal id `new` as a sentinel and mints a fresh draft
            // (`prepare-workspace-tab.ts`, `getPreparedTarget`); otherwise every later
            // `draft:new` link would restore the first link's saved text.
            let trimmed = draftId.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = trimmed == "new" ? DraftSession.makeDraftId() : draftId
            openNewSession(workspaceId: workspaceId, draftId: id)
            return
        default:
            break
        }

        if let agent = session.agents.first(where: { $0.workspaceId == workspaceId }) {
            select(agent.id, closeDrawer: false)
        } else if intent == nil {
            // No agent to show yet: the workspace still exists in the sidebar.
            drawer.open(.sidebar)
            return
        } else {
            openNewSession(workspaceId: workspaceId, userInitiated: false)
        }

        switch intent {
        case .some(.terminal(let terminalId)):
            panelTerminalId = terminalId
            drawer.open(.panel)
        case .some(.file(let path)):
            // Write the saved location first: the Files page opens it on its first mount, and
            // the request switches the panel's page (and covers an already-open Files page).
            WorkspaceFilesLocation.setStack([], openFile: path, in: workspaceId)
            panelFileRequest = WorkspacePanelFileRequest(path: path)
            drawer.open(.panel)
        case .some(.setup(let setupWorkspaceId)):
            deepLinkSheet = .setup(workspaceId: setupWorkspaceId)
        default:
            break
        }
    }

    /// The sheets a link can ask for. Schedules and Settings reuse the sidebar's own screens;
    /// History is upstream's `/sessions`; New workspace is `/new`, project and name included.
    @ViewBuilder private func deepLinkSheetContent(_ sheet: DeepLinkSheet) -> some View {
        switch sheet {
        case .schedules:
            ClaudeSchedulesView(session: session)
        case .sessions:
            ClaudeHistoryView(
                session: session,
                onClose: { deepLinkSheet = nil },
                onOpenAgent: { agentId in
                    deepLinkSheet = nil
                    select(agentId)
                },
                onRecoverWorkspace: { workspaceId in
                    deepLinkSheet = nil
                    presentWorkspaceRecovery(workspaceId)
                })
        case .settings(let hostSection):
            SettingsRoot(
                session: session, onDisconnect: onDisconnect,
                initialRoute: hostSection ? .overview : nil)
        case .newWorkspace(let projectID, let name):
            ClaudeNewWorkspaceSheet(
                session: session, defaultProjectId: projectID, initialName: name
            ) { result in
                deepLinkSheet = nil
                if let agentId = result.agentId {
                    select(agentId)
                } else if let workspaceId = result.workspaceId, let terminalId = result.terminalId {
                    applyWorkspaceIntent(workspaceId, intent: .terminal(terminalId))
                }
                if let message = result.message { toastCenter.show(message) }
            }
        case .setup(let workspaceId):
            if let workspace = session.workspaceDirectory.workspace(id: workspaceId) {
                WorkspaceSetupSheet(session: session, workspace: workspace)
            }
        }
    }

    private func select(_ agentId: String, closeDrawer: Bool = true) {
        // Leaving a New Agent draft with unsent content asks first; Discard then runs this.
        if leaveDecisionForDraft() == .prompt {
            pendingDraftLeave = .selectAgent(agentId, closeDrawer: closeDrawer)
            showsDiscardDraftPrompt = true
            return
        }
        performSelect(agentId, closeDrawer: closeDrawer)
    }

    private func performSelect(_ agentId: String, closeDrawer: Bool = true) {
        // Picking an agent always leaves the draft, even when it is the agent the sidebar still
        // shows selected: the row is the way back to the conversation.
        let changed = selectedAgentId != agentId
        // A pick from the sidebar or the panel cross-fades the main surface, like the draft's
        // first send; startup and automatic adoption (`closeDrawer: false`) stay unanimated.
        swapMainContent(animated: closeDrawer) {
            dropDraft()
            if changed {
                selectedAgentId = agentId
                conversation = session.conversation(for: agentId)
            }
        }
        if changed {
            let store = conversation
            Task {
                // Opening clears the badge on the daemon; refresh so the sidebar row agrees.
                guard store?.agent?.requiresAttention == true else { return }
                await store?.clearAttention()
                await session.refreshAgents()
            }
        }
        if closeDrawer, drawer.state == .sidebar { drawer.close() }
        rememberScreen()
    }

    // MARK: Startup

    /// Reopens the screen the app was left on: the last workspace and its tab — a conversation
    /// or an unsent new-session draft. Restore follows what was last opened, never the
    /// connection state; a host that is still connecting or offline keeps the target.
    /// `Upstream: docs/expo-router.md:37-45`,
    /// `packages/app/src/navigation/host-runtime-bootstrap.ts:141-171`.
    private func restoreStartupScreen() {
        guard selectedAgentId == nil, draft == nil else { return }
        guard let last = DraftStore.shared.lastScreen else {
            openStartupFallback()
            return
        }
        // Another host's screen: this host starts as it always did.
        if let hostId = last.hostId, let current = session.serverInfo?.serverId, hostId != current {
            openStartupFallback()
            return
        }
        // The remembered workspace is proven gone once the directory has loaded.
        if let workspaceId = last.workspaceId, session.workspaceDirectory.hasLoaded,
            session.workspaceDirectory.workspace(id: workspaceId) == nil
        {
            openStartupFallback()
            return
        }
        if let agentId = last.agentId {
            // A conversation loads its own snapshot, so a not-yet-listed agent is still restored.
            // An agent that left the list after it loaded is gone: the fallback takes over.
            if !session.agents.isEmpty, !session.agents.contains(where: { $0.id == agentId }) {
                openStartupFallback()
                return
            }
            select(agentId, closeDrawer: false)
            return
        }
        if let draftId = last.draftId {
            restoreDraft(workspaceId: last.workspaceId, draftId: draftId)
            return
        }
        openStartupFallback()
    }

    /// What launch does when there is nothing to restore, or the remembered screen is gone.
    private func openStartupFallback() {
        if let first = session.agents.first { select(first.id, closeDrawer: false) }
        showDefaultDraftIfIdle()
    }

    /// Puts back the unsent new-session draft, workspace id included: the directory may still be
    /// loading, so the draft keeps the remembered id and picks up its `cwd` once the workspace is
    /// known (`directoryLoaded`).
    private func restoreDraft(workspaceId: String?, draftId: String) {
        let workspace = workspaceId.flatMap { session.workspaceDirectory.workspace(id: $0) }
        drawer.close()
        selectedAgentId = nil
        conversation = nil
        // A restored screen is the user's: a late agent list must not yank them to a chat.
        draftOpenedByUser = true
        draft = DraftSession(
            workspaceId: workspaceId, cwd: workspace?.cwd ?? "",
            preferences: DraftStore.shared.formPreferences.draftPreferences, draftId: draftId,
            drafts: .shared)
        rememberScreen()
    }

    /// The directory has loaded: a restored draft learns its workspace's `cwd`, and a draft whose
    /// workspace turned out to be gone falls back to today's launch screen.
    private func directoryLoaded() {
        // A held workspace link is replayed first, but its screen must not skip the draft
        // reconciliation below: a cold link is held after `restoreStartupScreen()` already
        // restored a draft, which still needs its workspace's `cwd` (or to be dropped).
        let pending = pendingWorkspaceLink
        pendingWorkspaceLink = nil
        if let pending { applyWorkspaceIntent(pending.workspaceId, intent: pending.open) }
        if pending == nil, selectedAgentId == nil, draft == nil {
            restoreStartupScreen()
            return
        }
        if let draft, let workspaceId = draft.workspaceId {
            if let workspace = session.workspaceDirectory.workspace(id: workspaceId) {
                if draft.cwd.isEmpty {
                    draft.move(toWorkspace: workspace.id, cwd: workspace.cwd)
                }
            } else if draft.pendingPrompt == nil, draft.text.isEmpty {
                dropDraft()
                // The replayed link owns the screen; do not replace it with the launch fallback.
                if pending == nil {
                    openStartupFallback()
                    return
                }
            }
        }
        // Likewise, a link's screen must not be replaced by a default draft.
        if pending == nil { showDefaultDraftIfIdle() }
        rememberScreen()
    }

    // MARK: Last screen

    /// Keeps the screen that is on screen, so the next launch reopens it. Writes only when it
    /// changed (the store compares the record).
    /// `Upstream: packages/app/src/stores/last-workspace-selection.ts:50-63`.
    private func rememberScreen() {
        let screen: LastScreen
        if let conversation {
            let workspaceId =
                conversation.agent?.workspaceId
                ?? session.agents.first { $0.id == conversation.agentId }?.workspaceId
            screen = LastScreen(
                hostId: session.serverInfo?.serverId, workspaceId: workspaceId,
                agentId: conversation.agentId)
        } else if let draft {
            // A draft that is creating its agent is not a screen to reopen.
            guard draft.pendingPrompt == nil else { return }
            screen = LastScreen(
                hostId: session.serverInfo?.serverId, workspaceId: draft.workspaceId,
                draftId: draft.draftId)
        } else {
            return
        }
        DraftStore.shared.remember(screen)
    }

    // MARK: Drafts

    /// The draft system's one entry point: the sidebar's "New session" pill and each workspace's
    /// `+` (both `onNewSession(workspaceId:)`), the panel's Agents tab, the composer's menu, the
    /// command center and the deep links all land here.
    private func openNewSession(
        workspaceId: String?, userInitiated: Bool = true, draftId: String? = nil
    ) {
        // Replacing a draft that holds unsent content asks first; reopening the same draft does
        // not. Discard then runs this same navigation.
        if let draft, leavesDraft(draft, workspaceId: workspaceId, draftId: draftId),
            leaveDecisionForDraft() == .prompt
        {
            pendingDraftLeave = .newSession(
                workspaceId: workspaceId, userInitiated: userInitiated, draftId: draftId)
            showsDiscardDraftPrompt = true
            return
        }
        performOpenNewSession(
            workspaceId: workspaceId, userInitiated: userInitiated, draftId: draftId)
    }

    private func performOpenNewSession(
        workspaceId: String?, userInitiated: Bool = true, draftId: String? = nil
    ) {
        let directory = session.workspaceDirectory
        let onScreen = conversation?.agent?.workspaceId
        let resolved =
            workspaceId.flatMap { directory.workspace(id: $0) }
            ?? onScreen.flatMap { directory.workspace(id: $0) }
            ?? mostRecentWorkspace
        if userInitiated { draftOpenedByUser = true }
        drawer.close()
        var reusedDraft = false
        swapMainContent(animated: userInitiated) {
            // A new session is not the agent that was on screen: the draft replaces the chat, and
            // the sidebar stops marking a row as current.
            selectedAgentId = nil
            conversation = nil
            // A link's draft keeps its id: reopening the same one restores its text.
            if let draftId, let current = draft, current.draftId == draftId {
                reusedDraft = true
                return
            }
            if draftId == nil, let current = draft, current.workspaceId == resolved?.id,
                current.pendingPrompt == nil
            {
                reusedDraft = true
                return
            }
            let preferences =
                draft?.preferences ?? DraftStore.shared.formPreferences.draftPreferences
            // No workspace at all: the draft's hero offers "Add project" instead of a composer
            // (§2.2), so there is still somewhere to go.
            draft = DraftSession(
                workspaceId: resolved?.id, cwd: resolved?.cwd ?? "", preferences: preferences,
                draftId: draftId, drafts: .shared)
        }
        if !reusedDraft { rememberScreen() }
    }

    /// Whether opening a new session would replace `draft` rather than reuse it. Mirrors the
    /// reuse rules inside `performOpenNewSession`, so only a real replacement can prompt.
    private func leavesDraft(
        _ draft: DraftSession, workspaceId: String?, draftId: String?
    ) -> Bool {
        if let draftId, draft.draftId == draftId { return false }
        guard draftId == nil else { return true }
        let directory = session.workspaceDirectory
        let onScreen = conversation?.agent?.workspaceId
        let resolved =
            workspaceId.flatMap { directory.workspace(id: $0) }
            ?? onScreen.flatMap { directory.workspace(id: $0) }
            ?? mostRecentWorkspace
        return !(draft.workspaceId == resolved?.id && draft.pendingPrompt == nil)
    }

    /// The draft's leave decision: content asks, an empty or sent draft proceeds. The stored
    /// record is the source for attachments, which the in-memory session does not hold.
    private func leaveDecisionForDraft() -> DraftLeaveDecision {
        guard let draft else { return .proceed }
        let stored = DraftStore.shared.input(for: draft.key)
        return DraftLeaveDecision(
            hasContent: !draft.textIsBlank || stored?.hasContent == true,
            isSent: draft.isSent)
    }

    /// Discard: abandon the draft record, then run the navigation the user asked for.
    private func discardDraftAndContinue() {
        guard let pending = pendingDraftLeave else { return }
        pendingDraftLeave = nil
        if let draft { draft.discard() }
        switch pending {
        case .selectAgent(let agentId, let closeDrawer):
            performSelect(agentId, closeDrawer: closeDrawer)
        case .newSession(let workspaceId, let userInitiated, let draftId):
            performOpenNewSession(
                workspaceId: workspaceId, userInitiated: userInitiated, draftId: draftId)
        }
    }

    /// Changes what the main surface shows. Animated, it cross-fades (`Motion.fade`, which
    /// Reduce Motion shortens), so the swap does not cut under the sliding drawer.
    private func swapMainContent(animated: Bool, _ change: () -> Void) {
        if animated {
            withAnimation(Motion.fade.resolved(reduceMotion: reduceMotion)) { change() }
        } else {
            change()
        }
    }

    /// The workspace with the newest activity, for “New session” with no conversation on
    /// screen (§2.2).
    private var mostRecentWorkspace: WorkspaceDescriptor? {
        func stamp(_ workspace: WorkspaceDescriptor) -> Date {
            for value in [workspace.activityAt, workspace.lastUserMessageAt, workspace.createdAt] {
                if let value, let date = PaseoDate.parse(value) { return date }
            }
            return .distantPast
        }
        return session.workspaceDirectory.workspaces.max { stamp($0) < stamp($1) }
    }

    /// "New agent" in a conversation's menu: the typed text moves into the draft rather than
    /// being copied, so the conversation it came from is left empty.
    private func openNewAgent(prompt: String) {
        let from = conversation
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        openNewSession(workspaceId: from?.agent?.workspaceId)
        guard !trimmed.isEmpty else { return }
        if let current = draft, current.text.isEmpty { current.text = prompt }
        if from?.draft.trimmingCharacters(in: .whitespacesAndNewlines) == trimmed {
            from?.draft = ""
        }
    }

    private func openNewAgent(workspace: WorkspaceDescriptor) {
        openNewSession(workspaceId: workspace.id)
    }

    // MARK: Client slash commands

    /// `/clear`: swap the conversation for a fresh draft that starts from the agent's own setup,
    /// then let the controller archive the agent. The draft takes the screen first, so the agents
    /// list dropping the archived agent cannot yank the shell to another conversation.
    /// `Upstream: client-slash-commands/index.ts:67-78` (`buildDraftAgentSetup`) and
    /// `agent-panel.tsx:1713-1738`.
    private func replaceConversationWithDraft(from agent: AgentSnapshot) {
        drawer.close()
        // The fresh draft is the user's screen: a late agent list must not adopt an agent over it.
        draftOpenedByUser = true
        swapMainContent(animated: false) {
            selectedAgentId = nil
            conversation = nil
            draft = DraftSession(
                workspaceId: agent.workspaceId, cwd: agent.cwd,
                preferences: DraftPreferences(
                    providerId: agent.provider, modelId: agent.model,
                    // Upstream falls back to the runtime level when the requested one is absent;
                    // `effectiveThinkingOptionId` is this snapshot's version of it. Model and mode
                    // have no runtime fallback here: the snapshot carries no runtime model/mode.
                    thinkingOptionId: agent.thinkingOptionId ?? agent.effectiveThinkingOptionId,
                    modeId: agent.currentModeId),
                featureValues: Self.providerOptions(from: agent.features),
                drafts: .shared)
        }
        rememberScreen()
    }

    /// The agent's current provider options as a draft's feature values. Upstream copies
    /// `agent.options`; this client's snapshot carries the same controls as `features`, so a
    /// toggle keeps its value and a select keeps its chosen option.
    private static func providerOptions(from features: [AgentFeature]?) -> [String: JSONValue]? {
        guard let features else { return nil }
        var values: [String: JSONValue] = [:]
        for feature in features {
            switch feature {
            case .toggle(let toggle):
                values[toggle.id] = .bool(toggle.value)
            case .select(let select):
                if let value = select.value { values[select.id] = .string(value) }
            case .unknown:
                continue
            }
        }
        return values.isEmpty ? nil : values
    }

    // MARK: Draft creation

    /// The draft's send, owned by the shell (D2 §3): creation outlives the composer, which is
    /// destroyed by the swap, so no `@State` of a dying view is written after an `await`.
    private func submitDraft(_ submission: DraftSubmission) {
        guard let draft, !submission.isEmpty else { return }
        Task { await createAgent(from: draft, submission: submission) }
    }

    /// Creates the agent, then shows its conversation. `select` builds the conversation store on
    /// its own, so this never waits on `refreshAgents` (the agent update arrives on the
    /// subscription) and never polls: `DraftSession.create` has already cleared the pending
    /// bubble when it returns, so any wait here would flash the draft's hero before the swap.
    private func createAgent(from draft: DraftSession, submission: DraftSubmission) async {
        let session = self.session
        guard
            let agentId = await draft.create(
                using: session.agentControl, attachments: submission.attachments)
        else {
            // The draft stays: `error` shows inline and the composer restores its tray.
            return
        }
        // The agent exists: the draft is spent whether or not its screen is still the one on
        // show (upstream clears the draft's input on create success).
        draft.markSent()
        // A review pill that rode the create leaves the workspace: its drafts are sent and its
        // pill goes from every composer, even though this draft is already being swapped out
        // (upstream `clearSentAttachments`).
        if !submission.reviewDraftKeys.isEmpty {
            for key in submission.reviewDraftKeys {
                WorkspaceReviewDrafts.shared.clear(key: key)
            }
            WorkspaceReviewPillStore.shared.clear(keys: submission.reviewDraftKeys)
            ComposerAttachmentStore.shared.clearReview(submission.reviewDraftKeys)
        } else if let workspaceId = draft.workspaceId,
            let pill = WorkspaceReviewPillStore.shared.pill(forWorkspace: workspaceId)
        {
            // A review the user left unsent follows the new agent into its composer, the way
            // upstream's workspace-scoped attachment reaches every composer in the scope.
            ComposerAttachmentStore.shared.syncReview(
                pill.attachment, reviewDraftKey: pill.key, for: agentId)
        }
        // The user may have opened something else while the create was in flight; their screen
        // wins over this draft's.
        guard self.draft === draft else { return }
        withAnimation(Motion.fade.resolved(reduceMotion: reduceMotion)) {
            select(agentId)
        }
    }

    /// True when there is no draft, or one nobody has touched yet: the idle shell may still
    /// adopt an arriving agent in that case.
    private var draftIsUntouched: Bool {
        guard let draft else { return true }
        return !draft.isCreating && draft.pendingPrompt == nil
            && draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// No agent on screen and the directory is known: show the draft for the workspace that was
    /// last in use, as Claude's home does.
    private func showDefaultDraftIfIdle() {
        guard selectedAgentId == nil, draft == nil, session.workspaceDirectory.hasLoaded else {
            return
        }
        openNewSession(workspaceId: nil, userInitiated: false)
    }

    private func dropDraft() {
        // Dropping the screen must also finalise its record: the launch sweep has already run
        // this session, so a record left active (an attachment-only draft, whose text is empty)
        // would never be swept and would leak (dc66f296da).
        draft?.discard()
        draft = nil
        draftOpenedByUser = false
    }
}

/// A workspace link held until the directory has hydrated, so "missing" means archived rather
/// than not loaded yet.
private struct PendingWorkspaceLink: Equatable {
    var workspaceId: String
    var open: WorkspaceOpenIntent?
}

/// The same shell, under the name the app has always used.
public typealias PaseoShellView = ShellView
#endif
