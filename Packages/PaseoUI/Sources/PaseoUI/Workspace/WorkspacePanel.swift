#if canImport(UIKit)
import Combine
import PaseoStore
import SwiftUI
import UIKit

extension EnvironmentValues {
    /// The action an "Add to chat" button triggers. Internal, so the panel's pages can reach
    /// it without widening their fixed constructors. Nil disables the action.
    @Entry var mentionInChat: ChatMentionAction?
    /// The live-file watch (T11) for the workspace the panel shows. Published by the panel;
    /// consumed by the Files page and its viewer.
    @Entry var workspaceGitExtras: WorkspaceGitExtras?
}
/// The workspace panel: "inside this workspace" — its agents, files, changes and terminals. Slides
/// in from the right edge over the chat, mirroring the left sidebar drawer.
///
/// Agents are listed here, not in the sidebar: tap switches the chat to that agent (and closes
/// the panel). Files/Changes/Terminal construct the fixed stub-page contracts.
struct WorkspacePanel: View {
    let session: HostSession
    let workspace: WorkspaceDescriptor?
    /// The agent the chat is showing; marks the row and is not re-selected on tap.
    let currentAgentId: String?
    var onSelectAgent: (String) -> Void
    var onNewAgent: (WorkspaceDescriptor) -> Void
    /// Inserts `@relative/path ` into the open conversation's composer (see `ShellView`).
    var mentionInChat: ChatMentionAction?
    /// A terminal to select when the panel reaches the Terminal page (notification tap).
    var initialTerminalId: String? = nil
    /// A one-shot `?open=file:` request: switch to Files and show that file.
    var fileRequest: WorkspacePanelFileRequest? = nil
    /// Clears `fileRequest` as soon as it has been applied. The shell has already written the
    /// saved Files location, so the page still opens the file; a stale request never re-selects
    /// Files after the user left it.
    var onFileRequestConsumed: (() -> Void)? = nil
    /// Closes the panel: the header's back chevron (§1.3).
    var onClose: () -> Void
    /// A scene-local request to show a page (the diff track opens Changes). The panel clears it
    /// after applying it. Not shared storage: on iPad two windows can show the same workspace, and
    /// one window's diff pill must not retab the other window's panel.
    @Binding var pageRequest: Page?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.toast) private var toast
    @State private var page: Page
    @State private var checkout: CheckoutStore?
    @State private var gitExtras: WorkspaceGitExtras?
    @State private var renamingAgent: AgentSnapshot?
    @State private var agentPendingArchive: AgentSnapshot?
    @State private var renamingWorkspace = false
    /// The archive flow shared with the sidebar row menu (risk check, undo or confirmation).
    @State private var workspaceArchive = WorkspaceArchiveActions()
    @State private var renameText = ""
    @State private var showSetupSheet = false
    @State private var showImportSheet = false
    @State private var observedSetupWorkspaceId: String?
    /// The Terminal page's full-screen mode: the panel hides its own chrome for it.
    @State private var terminalFullScreen = false
    @Environment(\.shellDrawer) private var shellDrawer
    /// Whether the shell's drawer has the panel on screen. The page content is mounted only
    /// while this is true, so closing the panel stops its work; the tab is remembered separately.
    @Environment(\.isPanelVisible) private var isPanelVisible

    init(
        session: HostSession, workspace: WorkspaceDescriptor?, currentAgentId: String?,
        onSelectAgent: @escaping (String) -> Void,
        onNewAgent: @escaping (WorkspaceDescriptor) -> Void,
        mentionInChat: ChatMentionAction? = nil,
        initialTerminalId: String? = nil,
        pageRequest: Binding<Page?> = .constant(nil),
        fileRequest: WorkspacePanelFileRequest? = nil,
        onFileRequestConsumed: (() -> Void)? = nil,
        onClose: @escaping () -> Void = {}
    ) {
        self.session = session
        self.workspace = workspace
        self.currentAgentId = currentAgentId
        self.onSelectAgent = onSelectAgent
        self.onNewAgent = onNewAgent
        self.mentionInChat = mentionInChat
        self.initialTerminalId = initialTerminalId
        _pageRequest = pageRequest
        self.fileRequest = fileRequest
        self.onFileRequestConsumed = onFileRequestConsumed
        self.onClose = onClose
        // The last page is remembered per workspace; a notification tap lands on Terminal. The
        // page is scene state, not `@AppStorage`: two windows may show the same workspace, and
        // `@AppStorage` would retab both whenever either one changes. The last choice is still
        // persisted here and read back on the next launch.
        let key = Self.pageStorageKey(workspaceId: workspace?.id)
        let remembered = UserDefaults.standard.string(forKey: key).flatMap { Page(rawValue: $0) }
        let initial: Page = initialTerminalId != nil ? .terminal : .agents
        _page = State(initialValue: remembered ?? initial)
    }

    /// The per-workspace remembered page's defaults key.
    static func pageStorageKey(workspaceId: String?) -> String {
        "paseo.panel.page.\(workspaceId ?? "none")"
    }

    private func rememberPage() {
        UserDefaults.standard.set(page.rawValue, forKey: Self.pageStorageKey(workspaceId: workspace?.id))
    }

    /// Posted by `requestPage` so an already-mounted panel switches page at once. The page itself
    /// stays per-window `@State`; shared storage alone could not retab it without the coupling
    /// that lets one window's tab change retab another.
    static let pageRequestNotification = Notification.Name("paseo.panel.pageRequest")

    /// Asks the panel to open on `page` the next time it shows (and immediately, when it is
    /// already mounted). Used by the composer's review pill, whose tap opens the diff to edit its
    /// comments. Unlike a remembered-page write this is an explicit, one-off request.
    static func requestPage(_ page: Page, workspaceId: String) {
        UserDefaults.standard.set(
            page.rawValue, forKey: pageStorageKey(workspaceId: workspaceId))
        NotificationCenter.default.post(
            name: pageRequestNotification, object: nil,
            userInfo: ["page": page.rawValue, "workspaceId": workspaceId])
    }

    enum Page: String, CaseIterable {
        case agents
        case files
        case changes
        case terminal

        var title: String {
            switch self {
            case .agents: "Agents"
            case .files: "Files"
            case .changes: "Changes"
            case .terminal: "Terminal"
            }
        }

        /// UX-SPEC §0.3.
        var symbol: String {
            switch self {
            case .agents: "bubble.left.and.bubble.right"
            case .files: "folder"
            case .changes: "plus.forwardslash.minus"
            case .terminal: "apple.terminal"
            }
        }
    }

    /// Only the Terminal page goes full screen; leaving it shows the chrome again.
    private var isTerminalFullScreen: Bool {
        terminalFullScreen && page == .terminal && workspace != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if !isTerminalFullScreen {
                header
                setupQuietLine
                segmented
                    .padding(.horizontal, Space.lg)
                    .padding(.bottom, 10)
                ClaudeDivider()
            }
            dismissableContent
        }
        // One canvas for every panel page and pushed page (E2 §5): the panel fill, the same one
        // the Changes tab draws. The shell card behind it is never what shows through.
        .background { Palette.panel.ignoresSafeArea() }
        .environment(\.mentionInChat, mentionInChat)
        .environment(\.workspaceGitExtras, gitExtras)
        .onChange(of: initialTerminalId) { _, terminalId in
            if terminalId != nil { page = .terminal }
        }
        .onChange(of: page) { rememberPage() }
        .onChange(of: pageRequest) { _, request in
            guard let request else { return }
            page = request
            pageRequest = nil
        }
        // An explicit request from a composer that has no scene-local `pageRequest` binding (the
        // draft composer's review pill). Scoped to this workspace; see `requestPage`.
        .onReceive(NotificationCenter.default.publisher(for: Self.pageRequestNotification)) {
            note in
            guard
                let info = note.userInfo,
                info["workspaceId"] as? String == workspace?.id,
                let raw = info["page"] as? String,
                let requested = Page(rawValue: raw)
            else { return }
            page = requested
        }
        // A workspace `?open=file:` link lands on Files; the page opens the file from the saved
        // location the shell wrote before requesting it. The request is cleared as soon as it is
        // applied (upstream consumes the `open` param after reading it), so a panel rebuilt while
        // open cannot re-select Files later.
        .onChange(of: fileRequest) { _, request in
            applyFileRequest(request)
        }
        .onAppear {
            // Roots can be rebuilt with the request already set (a cold launch).
            applyFileRequest(fileRequest)
        }
        }
        // A closed panel reopens with its chrome.
        .onChange(of: isPanelVisible) { _, visible in
            if !visible { terminalFullScreen = false }
        }
        .task(id: isPanelVisible ? workspace?.id : nil) {
            guard !Task.isCancelled else { return }
            // Closed: drop the setup watch and the page's stores. The checkout and terminal
            // attachments are released by `releaseWorkspaceWork` when the page disappears.
            guard isPanelVisible else {
                await stopSetupObservation()
                guard !Task.isCancelled else { return }
                checkout = nil
                gitExtras = nil
                return
            }
            if let previous = observedSetupWorkspaceId, previous != workspace?.id {
                observedSetupWorkspaceId = nil
                await session.setupObservation.stopObserving(previous)
            }
            guard let workspace else {
                checkout = nil
                gitExtras = nil
                return
            }
            // `.task` runs on the main actor, so the stores are created without a hop.
            let store = session.checkout(for: workspace)
            let extras = session.gitExtras.workspace(for: store)
            guard isPanelVisible, !Task.isCancelled else {
                await session.closeCheckout(workspace.id)
                return
            }
            checkout = store
            gitExtras = extras
            observedSetupWorkspaceId = workspace.id
            await session.setupObservation.observe(workspace.id)
            // The workspace changed (or the panel closed) while the subscribe was in flight.
            guard !Task.isCancelled else {
                await session.setupObservation.stopObserving(workspace.id)
                return
            }
        }
        .sheet(isPresented: $showSetupSheet) {
            if let workspace {
                WorkspaceSetupSheet(session: session, workspace: workspace)
            }
        }
        .sheet(isPresented: $showImportSheet) {
            if let workspace {
                ImportSessionSheet(session: session, cwd: workspace.cwd, workspaceId: workspace.id) { agentId in
                    showImportSheet = false
                    onSelectAgent(agentId)
                }
            }
        }
        .onAppear {
            // The archived workspace is gone from the directory; the panel has nothing left to
            // show, so it dismisses the way the back chevron does.
            workspaceArchive.onArchived = { _ in close() }
        }
        .alert(
            "Rename workspace",
            isPresented: $renamingWorkspace
        ) {
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) { renamingWorkspace = false }
            Button("Rename") {
                guard let workspace else { return }
                let title = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                renamingWorkspace = false
                guard !title.isEmpty else { return }
                Task {
                    let renamed = await session.workspaceDirectory.renameWorkspace(
                        workspace.id, title: title)
                    if !renamed {
                        toast?.show(
                            session.workspaceDirectory.actionError
                                ?? "Couldn't rename the workspace.")
                    }
                }
            }
        } message: {
            Text("Choose a short name for this workspace.")
        }
        .alert(
            "Rename agent",
            item: $renamingAgent
        ) { agent in
            TextField("Name", text: $renameText)
            Button("Cancel", role: .cancel) {}
            Button("Rename") {
                let title = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !title.isEmpty else { return }
                Task {
                    await session.conversation(for: agent.id).rename(to: title)
                    await session.refreshAgents()
                }
            }
        } message: { _ in
            Text("Choose a short name for this agent.")
        }
        .confirmationDialog(
            "Archive agent?",
            item: $agentPendingArchive,
            titleVisibility: .visible
        ) { agent in
            Button("Archive", role: .destructive) { archive(agent) }
            Button("Cancel", role: .cancel) {}
        } message: { agent in
            Text(archiveMessage(for: agent))
        }
        .workspaceArchiveDialogs(workspaceArchive, session: session)
    }

    // MARK: Header

    /// The panel header (§1.3): a back chevron leading, the workspace name centered, and the
    /// page's secondary actions trailing. A horizontal drag on it dismisses the panel through the
    /// shell's pan.
    private var header: some View {
        ShellHeader(leading: .back({ goBack() })) {
            Text(workspaceTitle)
                .font(.paseo(.title))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
        } trailing: {
            Menu {
                if session.agentControl.isSupported {
                    Button("Import session", systemImage: "square.and.arrow.down") {
                        showImportSheet = true
                    }
                }
                if let workspace {
                    Button("Setup…", systemImage: "wrench.and.screwdriver") {
                        showSetupSheet = true
                    }
                    Button("Copy path", systemImage: "doc.on.doc") {
                        Clipboard.copy(workspace.cwd, toast: toast)
                    }
                    Divider()
                    // Upstream's workspace actions (`sidebar.workspace.actions`): rename, pin and
                    // archive. Their roads already live in `WorkspaceDirectory`.
                    Button("Rename workspace", systemImage: "pencil") {
                        renameText = workspace.title ?? ""
                        renamingWorkspace = true
                    }
                    if session.workspaceDirectory.supportsWorkspacePinning {
                        Button(
                            workspace.isPinned ? "Unpin" : "Pin to top",
                            systemImage: workspace.isPinned ? "pin.slash" : "pin"
                        ) {
                            Task {
                                let pinned = await session.workspaceDirectory.setPinned(
                                    workspace.id, !workspace.isPinned)
                                if !pinned {
                                    toast?.show(
                                        session.workspaceDirectory.actionError
                                            ?? "Couldn't change the pin.")
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Archive workspace", systemImage: "archivebox", role: .destructive) {
                        workspaceArchive.request(workspace, session: session, toast: toast)
                    }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.glyph(.regular, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel("Workspace actions")
        }
        .padding(.top, Space.xs)
        .contentShape(.rect)
    }

    /// Serif 20 headline: the workspace title, or the branch when there is no title.
    private var workspaceTitle: String {
        guard let workspace else { return "Workspace" }
        if let title = workspace.title,
            !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            return title
        }
        return workspace.branch ?? workspace.name
    }

    /// The back chevron: one level up when the Files page has pushed a folder or file, the panel
    /// closes only from the root.
    private func goBack() {
        if let pop = shellDrawer?.panelPopOne {
            pop()
        } else {
            close()
        }
    }

    /// The panel closes through the shell's drawer: the back button is one of its dismissal
    /// routes (UX-SPEC §1.3).
    private func close() {
        if let shellDrawer {
            shellDrawer.close()
        } else {
            onClose()
        }
    }

    /// Switches to Files for a `?open=file:` request and consumes it. The file itself comes from
    /// the saved Files location the shell wrote before sending the request, so clearing it here
    /// loses nothing and keeps it from re-applying on a later panel rebuild.
    private func applyFileRequest(_ request: WorkspacePanelFileRequest?) {
        guard request != nil else { return }
        page = .files
        onFileRequestConsumed?()
    }

    @ViewBuilder private var dismissableContent: some View {
        if isPanelVisible {
            PanelPage {
                content
            }
            .onDisappear {
                if let workspace {
                    releaseWorkspaceWork(workspace)
                }
            }
        } else {
            EmptyView()
        }
    }

    /// Stops the setup watch. Used when the panel closes and when the workspace changes.
    private func stopSetupObservation() async {
        if let previous = observedSetupWorkspaceId {
            observedSetupWorkspaceId = nil
            await session.setupObservation.stopObserving(previous)
        }
    }

    /// Releases the page's stores when the panel closes or the workspace changes: the checkout
    /// (and its diff subscription) and the workspace's terminal attachments. Both are recreated
    /// lazily on the next open.
    private func releaseWorkspaceWork(_ workspace: WorkspaceDescriptor) {
        checkout = nil
        gitExtras = nil
        session.terminals.close(workspaceId: workspace.id)
        let session = self.session
        let workspaceId = workspace.id
        Task {
            await session.closeCheckout(workspaceId)
            await session.setupObservation.stopObserving(workspaceId)
        }
    }

    // MARK: Setup quiet line

    /// A quiet status line above the page switcher, shown only while setup is running, failed or
    /// blocked. Tap opens the setup sheet. Hidden entirely otherwise.
    @ViewBuilder private var setupQuietLine: some View {
        if let workspace, let snapshot = session.setupObservation.snapshot(for: workspace.id),
            snapshot.status == .running || snapshot.status == .failed || snapshot.status == .blocked
        {
            Button {
                showSetupSheet = true
            } label: {
                HStack(spacing: Space.sm) {
                    setupGlyph(snapshot.status)
                    Text(setupLineText(snapshot))
                        .font(.paseo(.footnote, weight: .medium))
                        .foregroundStyle(setupLineInk(snapshot.status))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(Palette.tertiaryInk)
                }
                .contentShape(Rectangle())
                .padding(.horizontal, Space.lg)
                .padding(.vertical, Space.sm)
                .background(Palette.quoteWash)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(setupLineText(snapshot)). Opens setup details.")
        }
    }

    private func setupLineText(_ snapshot: WorkspaceSetupSnapshot) -> String {
        switch snapshot.status {
        case .running: return "Setting up…"
        case .failed: return "Setup failed"
        case .blocked:
            if let blocked = snapshot.blockedSource {
                return "Blocked on change request #\(blocked.number)"
            }
            return "Setup blocked"
        default: return "Setup"
        }
    }

    private func setupLineInk(_ status: WorkspaceSetupStatus) -> Color {
        switch status {
        case .failed: Palette.failureInk
        case .blocked: Palette.warning
        default: Palette.secondaryInk
        }
    }

    @ViewBuilder private func setupGlyph(_ status: WorkspaceSetupStatus) -> some View {
        switch status {
        case .running:
            ProgressView().controlSize(.mini).tint(Palette.secondaryInk)
        case .failed:
            Image(systemName: "xmark.circle.fill")
                .font(.glyph(.small, weight: .medium))
                .foregroundStyle(Palette.failureInk)
        case .blocked:
            Image(systemName: "clock.badge.exclamationmark")
                .font(.glyph(.small, weight: .medium))
                .foregroundStyle(Palette.warning)
        default:
            EmptyView()
        }
    }

    // MARK: Page switcher

    private var segmented: some View {
        Picker(
            "Workspace page",
            selection: $page.animation(Motion.disclosure.resolved(reduceMotion: reduceMotion))
        ) {
            ForEach(Page.allCases, id: \.self) { option in
                Label(option.title, systemImage: option.symbol)
                    .tag(option)
            }
        }
        .pickerStyle(.segmented)
        .paseoFeedback(.selection, trigger: page)
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if let workspace {
            switch page {
            case .agents:
                agentsPage(workspace: workspace)
            case .files:
                filesPage
            case .changes:
                changesPage
            case .terminal:
                WorkspaceTerminalsView(
                    session: session, workspace: workspace, initialTerminalId: initialTerminalId,
                    isFullScreen: $terminalFullScreen)
            }
        } else {
            unavailable
        }
    }

    @ViewBuilder private var filesPage: some View {
        if let checkout {
            WorkspaceFilesView(checkout: checkout, initialFile: fileRequest?.path)
        } else {
            loadingPage
        }
    }

    @ViewBuilder private var changesPage: some View {
        if let checkout {
            WorkspaceChangesView(
                session: session, checkout: checkout, agentId: currentAgentId)
        } else {
            loadingPage
        }
    }

    private var loadingPage: some View {
        LoadingState()
    }

    private var unavailable: some View {
        EmptyState(
            title: "No workspace selected",
            message: "Open a workspace from the sidebar to fill this panel.")
    }

    // MARK: Agents page

    private func agentsPage(workspace: WorkspaceDescriptor) -> some View {
        let agents = session.agents.filter { $0.workspaceId == workspace.id }
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ListRow(
                    title: "New session",
                    systemImage: "plus",
                    action: { onNewAgent(workspace) }
                )
                if agents.isEmpty {
                    EmptyState(
                        systemImage: "bubble.left.and.bubble.right",
                        title: "No agents in this workspace yet.")
                    .padding(.vertical, Space.xxl)
                } else {
                    ForEach(agents) { agent in
                        RowDivider()
                        agentRow(agent)
                    }
                }
            }
            .padding(.horizontal, Space.md)
            .padding(.top, Space.sm)
            .padding(.bottom, Space.lg)
        }
        .scrollIndicators(.hidden)
    }

    private func agentRow(_ agent: AgentSnapshot) -> some View {
        let current = agent.id == currentAgentId
        let subtitle: String = {
            let meta = agentMeta(agent)
            guard let stamp = activityDate(agent) else { return meta }
            return "\(meta) · \(PaseoFormat.relative(stamp))"
        }()
        return HStack(spacing: 0) {
            StatusDot(agentStatusState(agent))
                .padding(.leading, Space.lg)
            ListRow(
                title: agent.title ?? "New agent",
                subtitle: subtitle,
                accessory: current ? .checkmark(true) : .none,
                action: { onSelectAgent(agent.id) }
            )
        }
        .contentShape(.rect)
        .contextMenu {
            Button("Open", systemImage: "arrow.up.right") {
                onSelectAgent(agent.id)
            }
            Button("Rename…", systemImage: "pencil") {
                renameText = agent.title ?? ""
                renamingAgent = agent
            }
            // Upstream `workspace-tab-menu.ts` puts resume before agent id for agent tabs.
            Button("Copy resume command", systemImage: "doc.on.doc") {
                agent.copyResumeCommand(in: toast)
            }
            Button("Copy agent ID", systemImage: "doc.on.doc") {
                Clipboard.copy(agent.id, toast: toast)
                Haptics.light()
            }
            Divider()
            Button("Archive", systemImage: "archivebox", role: .destructive) {
                requestArchive(agent)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityValue(current ? "Current agent" : "")
    }

    private func agentStatusState(_ agent: AgentSnapshot) -> StatusDot.State {
        switch agent.attention {
        case .permission: return .attention
        case .error: return .failed
        case .finished: return .unread
        case .unknown, nil: break
        }
        switch agent.status {
        case .running: return .running
        case .error: return .failed
        case .initializing, .idle, .closed, .unknown: return .idle
        }
    }

    /// Confirm only while the agent is running; otherwise archive at once with an Undo toast.
    private func requestArchive(_ agent: AgentSnapshot) {
        if agent.status == .running {
            agentPendingArchive = agent
        } else {
            archive(agent)
        }
    }

    private func archive(_ agent: AgentSnapshot) {
        Task {
            await session.conversation(for: agent.id).archive()
            await session.refreshAgents()
            Haptics.light()
            toast?.show(
                "Agent archived",
                undo: {
                    Task {
                        _ = await session.agentLifecycle.unarchive(agentId: agent.id)
                        await session.refreshAgents()
                    }
                })
        }
    }

    private func agentMeta(_ agent: AgentSnapshot) -> String {
        let provider = session.agentControl.provider(agent.provider)?.label ?? agent.provider
        guard let model = agent.model else { return provider }
        let label =
            session.agentControl.models(forProvider: agent.provider)
                .first(where: { $0.id == model })?.label ?? model
        return "\(provider) · \(label)"
    }

    /// `updatedAt`, falling back to `lastUserMessageAt` — the list is newest-first either way.
    private func activityDate(_ agent: AgentSnapshot) -> Date? {
        for stamp in [agent.updatedAt, agent.lastUserMessageAt] {
            if let stamp, let date = PaseoDate.parse(stamp) { return date }
        }
        return nil
    }

    private func archiveMessage(for agent: AgentSnapshot) -> String {
        if agent.status == .running {
            return "This agent is still running. Archiving it will stop the agent."
        }
        return "The agent will be archived."
    }
}
#endif
