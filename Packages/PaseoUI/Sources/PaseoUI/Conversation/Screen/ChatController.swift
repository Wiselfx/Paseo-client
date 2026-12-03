#if canImport(UIKit)
import Observation
import PaseoStore
import SwiftUI
import Synchronization
import UIKit
import UniformTypeIdentifiers

extension EnvironmentValues {
    /// The open conversation's verbs; nil outside a conversation (previews, the draft screen).
    @Entry var chatActions: ChatActions?
}
// MARK: - Controller

/// Everything the conversation screen does that is not a SwiftUI handle: state that must survive a
/// body re-evaluation, and the ops the views call. One per open agent, in the screen's `@State`.
///
/// Nothing here is read by `ChatScreen.body` except `find.isOpen`; each child view reads only the
/// properties it draws, so typing re-evaluates the composer and streaming re-evaluates the last
/// turn row and the status line.
@MainActor @Observable final class ChatController {
    let session: HostSession
    let store: ConversationStore

    /// The shell's callbacks, forwarded unchanged.
    var onOpenSidebar: (() -> Void)?
    var onOpenPanel: (() -> Void)?
    /// Opens the workspace panel on its Changes page (the diff-stat track).
    var onOpenChanges: (() -> Void)?
    /// Reveals a workspace-relative path in the panel's Files page (the file-link menu).
    var onRevealInFiles: ((String) -> Void)?
    var onBack: (() -> Void)?
    var onNewAgent: ((String) -> Void)?
    var onForkAgent: ((String) -> Void)?
    var onOpenAgent: ((String) -> Void)?
    /// `/clear`'s shell verb: show a fresh draft built from this agent before the agent is
    /// archived. The controller hands over the snapshot so the draft starts with the same
    /// provider, cwd, mode, model, thinking and provider options (`buildDraftAgentSetup`).
    var onReplaceAgentWithDraft: ((AgentSnapshot) -> Void)?

    /// The transcript's verbs, put in the environment by `ChatScreen`.
    let actions: ChatActions
    /// The cards' verbs (G1 §1.2): the same instance for the screen's life, so it is never
    /// part of any row's `==`. Wired once in `configureActions`; cards read values from it.
    let richActions = RichActions()

    // Sheet routing.
    var sheet: ClaudeChatSheet?
    var showContextSheet = false
    var showFullScreenComposer = false
    var openFilePath: String?
    /// The line or line range the link that opened `openFilePath` named (RC22); nil for a
    /// plain file link.
    var openFileLine: FileLineTarget?
    /// A file prepared for the share sheet from a chat file link's menu (cb5bcb5a60).
    var shareFileItem: FileLinkShareItem?
    /// `openFilePath` as the file-viewer sheet's presentation flag: dismissing clears the path.
    var isFileViewerOpen: Bool {
        get { openFilePath != nil }
        set {
            if !newValue {
                openFilePath = nil
                openFileLine = nil
            }
        }
    }

    // Find.
    let find = ChatFind()

    // Follow and anchor.
    var isFollowing = true
    var anchoringToAnswer = false
    /// "Back to the end" is on screen. Set by the transcript from the reader's distance from the
    /// end of the content: it flips only when that distance crosses a real screen, never per
    /// scroll frame and never because the keyboard moved (D1 §3, H2 §2, J3 §3).
    var backToEnd = BackToEndState()
    /// Whether the button is offered. Read by the button alone.
    var showsBackToEnd: Bool { backToEnd.isShowing }
    /// The header is out of the way while you read forward. The transcript owns the rule (its
    /// scroll distance accumulates in a non-observed box) and writes this one `Bool` only when
    /// the bar flips; only the top chrome reads it (H2 §3).
    var headerHidden = false
    /// A jump the transcript still owes (`jumpToPrompt` records it here).
    var pendingJump: TranscriptJump?

    // Rewind, rename, archive.
    var pendingRewind: PendingRewind?
    var rewindInFlight = false
    var renamingAgent = false
    var renameText = ""
    var archiveConfirm = false
    /// A cancellation started by Escape is in flight. Upstream's `isCancellingAgent`
    /// (`composer/index.tsx:597`): a second Escape must not send another cancel.
    @ObservationIgnored private var interruptInFlight = false

    // Provider rows.
    var hiddenSubagentIds: Set<String> = []

    // Slash commands.
    var slashCommands: [AgentSlashCommand] = []
    var slashState: SlashCommandPhase = .idle
    var slashError: String?

    // Mentions.
    var mentionIndex = MentionIndex()
    var mentionMatches: [MentionIndexRow] = []
    var recentMentions: [String] = []
    var mentionDebounce: Task<Void, Never>?

    // The queue and the attachment tray are app-scoped stores: they survive agent switches.
    var composerQueue = ComposerQueueStore.shared
    var attachmentStore = ComposerAttachmentStore.shared

    // Dictation and realtime voice.
    var dictation = DictationController()
    /// Built when voice mode or the thinking tone first needs it (W1): creating it loads the audio
    /// frameworks (`AVAudioFormat`) and ran for every chat opened, though most never use voice.
    /// Teardown paths use `voiceEngineIfCreated` so they never build one just to stop it.
    @ObservationIgnored private var voiceEngineStorage: VoiceAudioEngine?
    var voiceEngine: VoiceAudioEngine {
        if let voiceEngineStorage { return voiceEngineStorage }
        let engine = VoiceAudioEngine()
        voiceEngineStorage = engine
        return engine
    }
    var voiceEngineIfCreated: VoiceAudioEngine? { voiceEngineStorage }

    // The mascot's machine and its one-shot baselines.
    /// The machine's memory (last activity, queued moments). Not observed: a keystroke feeds it
    /// `.userActivity`, and assigning a tracked struct notified every reader on every key (W1). The
    /// views read `mascotState`, which is written only when the crab's state really changes.
    @ObservationIgnored var mascot = MascotStateMachine()
    var mascotState: MascotState = .idle
    var showCostBubble = false
    var signalledToolFailureIds: Set<String> = []
    var compactionOpen = false
    var attentionActive = false
    var mascotSeeded = false
    var mascotSeqFloor = Int.max
    var mascotLiveTurnId: String?

    /// An inline prose image the reader tapped, for the full-screen viewer (`ChatSheets`).
    var inlineImage: InlineProseImage?
    /// A tool call's own diff, opened from the turn changes card (G6 C11).
    var diffDocument: ClaudeDiffDocument?
    /// A provider subagent pushed from its tool call's row card (C4 §9.4):
    /// the read-only timeline page, presented as a sheet (the transcript has no
    /// NavigationStack to push onto).
    var pushedSubagent: ProviderSubagent?
    /// The artifact on the full-screen page (`ChatSheets`). Setting it raises
    /// `artifactPageOpen`, which yields the transcript's pooled web views to the page.
    var artifactDocument: ArtifactDocument? {
        didSet { richActions.artifactPageOpen = artifactDocument != nil }
    }

    /// The shell's toast center, injected by `ChatScreen` (`@Environment(\.toast)`).
    var toastCenter: ToastCenter?

    /// Follows each agent/host capability change; see `startAvailabilityTracking`.
    private var availabilityTask: Task<Void, Never>?
    /// The mirrors' observation loops (home directory, subagents, PR status, connection, workspace
    /// registration). Each is one `for await` over `Observations`, cancelled with the controller.
    private var mirrorTasks: [Task<Void, Never>] = []
    /// Inline images, by `(workspaceId, path, width bucket)`. Bounded by count and bytes: a long
    /// conversation full of screenshots must not hold every decoded bitmap for the life of the
    /// screen (H5 round 2). `loadImage` passes a real cost, or `totalCostLimit` could never bite.
    let imageCache: NSCache<NSString, UIImage> = {
        let cache = NSCache<NSString, UIImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 48 * 1024 * 1024
        return cache
    }()
    /// The §12 network signal (G2). Owned here so its life matches the conversation's; cards
    /// read only the derived condition on `RichActions` (R-1).
    private var pathMonitor: NetworkPathMonitor?

    init(
        session: HostSession, store: ConversationStore, onOpenSidebar: (() -> Void)? = nil,
        onOpenPanel: (() -> Void)? = nil, onOpenChanges: (() -> Void)? = nil,
        onRevealInFiles: ((String) -> Void)? = nil,
        onBack: (() -> Void)? = nil,
        onNewAgent: ((String) -> Void)? = nil, onForkAgent: ((String) -> Void)? = nil,
        onOpenAgent: ((String) -> Void)? = nil,
        onReplaceAgentWithDraft: ((AgentSnapshot) -> Void)? = nil
    ) {
        self.session = session
        self.store = store
        self.onOpenSidebar = onOpenSidebar
        self.onOpenPanel = onOpenPanel
        self.onOpenChanges = onOpenChanges
        self.onRevealInFiles = onRevealInFiles
        self.onBack = onBack
        self.onNewAgent = onNewAgent
        self.onForkAgent = onForkAgent
        self.onOpenAgent = onOpenAgent
        self.onReplaceAgentWithDraft = onReplaceAgentWithDraft
        self.actions = ChatActions()
        // DV2: dictation streams to the host's STT when it advertises readiness; the
        // controller falls back to the on-device recognizer otherwise.
        dictation.host = session
        PaseoPerf.count("ChatController.init")
        configureActions()
    }

    /// The closures `TurnRow` and its children call. They read the store at fire time, never in a
    /// body, so wiring them here does not subscribe anything.
    private func configureActions() {
        actions.agentTitle = { [weak self] id in
            self?.session.agents.first(where: { $0.id == id })?.title
        }
        actions.openFile = { [weak self] path in
            self?.openFileViewer(at: path)
        }
        actions.showDiff = { [weak self] document in
            self?.diffDocument = document
        }
        actions.markdown = { [weak self] action in
            self?.handleMarkdown(action)
        }
        actions.rewind = { [weak self] scope, messageId in
            self?.pendingRewind = PendingRewind(messageId: messageId, scope: scope)
        }
        actions.fork = { [weak self] target, row in
            await self?.forkInto(target, boundary: row.seqEnd)
        }
        actions.forkInFlight = { [weak self] target in
            await self?.forkInto(target, boundary: nil)
        }
        startHomeDirectoryMirror()
        startInlineReferencesMirror()
        richActions.openFile = { [weak self] path in
            self?.openFileViewer(at: path)
        }
        richActions.fileLinkDisplayPath = { [weak self] path in
            self?.fileLinkDisplayPath(path) ?? path
        }
        richActions.revealFileInFiles = { [weak self] path in
            self?.revealFileInFiles(path)
        }
        richActions.shareFile = { [weak self] path in
            self?.shareFile(path)
        }
        richActions.openDiff = { [weak self] turnID, path in
            self?.openDiff(turnID: turnID, path: path)
        }
        richActions.openMediaItem = { [weak self] item in
            self?.openMediaItem(item)
        }
        richActions.openSubagent = { [weak self] subagent in
            self?.pushedSubagent = subagent
        }
        startSubagentsMirror()
        richActions.openArtifact = { [weak self] document in
            self?.artifactDocument = document
        }
        richActions.addImageToChat = { [weak self] fileName, data in
            guard let self else { return }
            self.attachmentStore.addImage(
                data: data, fileName: fileName, to: self.store.agentId, store: self.store)
        }
        richActions.openPRPane = { [weak self] in
            // The PR pane lives in the workspace panel; deep-linking to its tab needs
            // shell plumbing (cut in G9: the live card is the deliverable, and the
            // panel remembers its page). One tap away via the existing route.
            self?.onOpenPanel?()
        }
        richActions.githubLookup = { [weak self] parsed in
            await self?.lookupGitHub(parsed)
        }
        richActions.listDaemonDirectory = { [weak self] workspaceID, dir in
            guard let self,
                let descriptor = self.session.workspaceDirectory.workspace(id: workspaceID)
            else { return nil }
            return try? await self.session.checkout(for: descriptor).files.entries(at: dir)
        }
        startCheckoutPRMirror()
        // The pipeline's only daemon entry: socket bytes in, decoded pixels out. The fetch
        // reads the live agent at call time and runs off main inside the driver. Registered
        // per workspace (last registration wins) and unregistered in `deinit`, so a stale
        // controller never answers — or blocks — another conversation's images.
        richActions.linkCondition = MediaLinkCondition(offline: false)
        // The workspace id can arrive after this controller exists (R1 restores the last
        // screen before the agent snapshot): the registration follows it (V1.1).
        startDaemonFetchRegistration()
        startMediaLinkUpdates()
        refreshAvailability()
        startAvailabilityTracking()
        startConnectionRefresh()
    }

    /// Registers the daemon read for the agent's workspace and keeps it following that id
    /// (V1.1). A restored chat renders before its agent snapshot, so `store.agent` can be nil
    /// here and the workspace id lands a moment later; the registration then follows every
    /// change, exactly once per id, and the previous workspace's entry is unregistered. The
    /// pipeline starts the loads that parked while no reader existed, so cards already on
    /// screen stop waiting the moment the id is known.
    private func startDaemonFetchRegistration() {
        syncDaemonFetchRegistration()
        let store = self.store
        mirrorTasks.append(
            Task { @MainActor [weak self] in
                for await _ in Observations({ store.agent?.workspaceId }) {
                    guard let self else { return }
                    self.syncDaemonFetchRegistration()
                }
            })
    }

    private func syncDaemonFetchRegistration() {
        let workspaceID = store.agent?.workspaceId
        // Cards build their daemon refs from this value; assigning it is O(1) and the
        // observation only fires when it actually changed (RichActions is @Observable).
        if richActions.daemonWorkspaceID != workspaceID {
            richActions.daemonWorkspaceID = workspaceID
        }
        guard let change = daemonFetchRegistration.begin(workspaceID: workspaceID) else { return }
        if let previous = change.previous {
            Task {
                await MediaPipeline.shared.unregisterDaemonFetch(
                    for: previous.workspaceID, token: previous.token)
            }
        }
        guard let workspaceID else { return }
        let generation = change.generation
        Task { @MainActor [weak self] in
            let token = await MediaPipeline.shared.registerDaemonFetch(
                for: workspaceID,
                { [weak self] ref, maxBytes in
                    // The resolver runs off the main actor; the store, the session and
                    // the checkout are main-actor isolated, so it hops once into
                    // `fetchDaemonMedia`, which suspends on the socket (never blocks).
                    await self?.fetchDaemonMedia(ref: ref, maxBytes: maxBytes) ?? .unavailable
                })
            guard let self else {
                Task {
                    await MediaPipeline.shared.unregisterDaemonFetch(
                        for: workspaceID, token: token)
                }
                return
            }
            guard self.daemonFetchRegistration.settle(token: token, generation: generation)
            else {
                // The agent moved to another workspace while this registration was in
                // flight: the entry it just made is stale, so take it back down.
                await MediaPipeline.shared.unregisterDaemonFetch(
                    for: workspaceID, token: token)
                return
            }
        }
    }

    /// One daemon read for the media pipeline (G2). A resolver is registered *for* its
    /// workspace and the checkout is per workspace, not per agent, so the only check is
    /// that the workspace descriptor still exists.
    private func fetchDaemonMedia(ref: DaemonFileRef, maxBytes: Int) async -> DaemonMediaResult {
        guard
            let descriptor = self.session.workspaceDirectory.workspace(
                id: ref.workspaceID)
        else { return .unavailable }
        let checkout = self.session.checkout(for: descriptor)
        do {
            // V3: the binary file channel. The inline JSON read carries bytes for images only;
            // video, audio and every other binary file arrive as streamed frames, assembled off
            // the main actor by the checkout's `BinaryFileReads`.
            let file = try await checkout.files.fetchBytes(
                ref.path, maxBytes: maxBytes)
            return .bytes(
                DaemonFileBytes(data: file.data, revision: file.revision))
        } catch let error as PaseoStoreError {
            // The daemon stats before it transfers: over `maxBytes` it
            // answers "File is too large to display" with no file. That
            // text is the frozen reference's, so the match is
            // upstream-string-dependent — the one place that may know it.
            if case .missingFile(_, let message) = error,
                message?.localizedCaseInsensitiveContains("too large")
                    == true
            {
                return .tooLarge
            }
            return .unavailable
        } catch {
            return .unavailable
        }
    }

    /// The workspace id plus the registration token, for `deinit`. A small box so
    /// the values survive without isolation: written once in `configureActions`, read
    /// when the controller goes away. Unregistration only removes the entry holding its
    /// own token, so a dead controller never unregisters its successor.
    private let daemonFetchRegistration = DaemonFetchRegistration()

    isolated deinit {
        PaseoPerf.count("ChatController.deinit")
        availabilityTask?.cancel()
        for task in mirrorTasks { task.cancel() }
        // DV2: a dictation left running when the chat closes must release its daemon stream,
        // not leave the host's STT session (and the mic) alive.
        dictation.stop(keepingDraft: true)
        // A dead controller must not resolve another screen's images. The actor hop
        // cannot run synchronously here, so the unregister rides an unstructured task
        // carrying only values (never self).
        let registration = daemonFetchRegistration.snapshot()
        if let workspaceID = registration.workspaceID, let token = registration.token {
            Task {
                await MediaPipeline.shared.unregisterDaemonFetch(
                    for: workspaceID, token: token)
            }
        }
    }

    // MARK: Checkout PR mirror + GitHub lookup (G9 C7/C13)

    /// The checkout the open agent belongs to, if any.
    private var currentCheckout: CheckoutStore? {
        guard let agent = store.agent,
            let workspaceId = agent.workspaceId,
            let descriptor = session.workspaceDirectory.workspace(id: workspaceId)
        else { return nil }
        return session.checkout(for: descriptor)
    }

    /// Mirrors the agent's working directory into `RichActions` (J2): prose resolves
    /// `![a](~/shots/a.png)` and `[doc](docs/a.pdf)` against it. One write per change,
    /// never per scroll frame — the same mirror pattern as the PR status (R-1).
    private func startHomeDirectoryMirror() {
        richActions.homeDirectory = store.agent?.cwd
        let store = self.store
        mirrorTasks.append(
            Task { @MainActor [weak self] in
                for await cwd in Observations({ store.agent?.cwd }) {
                    guard let self else { return }
                    // The first value is the one already written above.
                    if self.richActions.homeDirectory != cwd { self.richActions.homeDirectory = cwd }
                }
            })
    }

    /// Mirrors the workspace remote and the agent's command names into prose (CH29): forge
    /// shorthand and `/command` links resolve from one small value, and the mirror follows the
    /// workspace, the checkout's remote and the slash-command list like the other card values
    /// (R-1). Nil when neither applies, so the common open parse is the plain one.
    private func startInlineReferencesMirror() {
        syncInlineReferences()
        mirrorTasks.append(
            Task { @MainActor [weak self] in
                for await _ in Observations({ [weak self] in self?.inlineReferenceContext() }) {
                    guard let self else { return }
                    self.syncInlineReferences()
                }
            })
    }

    func syncInlineReferences() {
        let context = inlineReferenceContext()
        if richActions.inlineReferences != context { richActions.inlineReferences = context }
    }

    private func inlineReferenceContext() -> InlineReferenceContext? {
        var remote: String?
        var forge: String?
        if let workspaceId = store.agent?.workspaceId,
            let descriptor = session.workspaceDirectory.workspace(id: workspaceId)
        {
            remote = descriptor.gitRuntime?.remoteUrl
            forge = descriptor.forge
        }
        // The checkout status carries the remote too (and it can land after the descriptor).
        if remote == nil { remote = currentCheckout?.status?.remoteUrl }
        let names = Set(slashCommands.map(\.name))
        guard remote != nil || !names.isEmpty else { return nil }
        return InlineReferenceContext(forge: forge, remoteURL: remote, commandNames: names)
    }

    /// Mirrors the provider subagents into the cards by tool call id (C4 §9.4): one
    /// write per list change, never per scroll frame. Cards read only the value (R-1).
    private func startSubagentsMirror() {
        mirrorSubagents(store.subagents.items)
        let subagents = store.subagents
        mirrorTasks.append(
            Task { @MainActor [weak self] in
                for await items in Observations({ subagents.items }) {
                    guard let self else { return }
                    self.mirrorSubagents(items)
                }
            })
    }

    private func mirrorSubagents(_ items: [ProviderSubagent]) {
        let byCallId = Dictionary(
            uniqueKeysWithValues: items.compactMap { item in
                item.toolCallId.map { ($0, item) }
            })
        // The loop's first value repeats the one written at start.
        if richActions.subagentsByCallId != byCallId { richActions.subagentsByCallId = byCallId }
    }

    /// Mirrors the live PR status into the cards (C13): one write per change, never per
    /// scroll frame. Cards read only the value (R-1).
    private func startCheckoutPRMirror() {
        richActions.checkoutPR = currentCheckout?.prStatus
        mirrorTasks.append(
            Task { @MainActor [weak self] in
                for await status in Observations({ [weak self] in self?.currentCheckout?.prStatus }) {
                    guard let self else { return }
                    // The first value is the one already written at start.
                    if self.richActions.checkoutPR != status { self.richActions.checkoutPR = status }
                }
            })
    }

    /// Same-repo GitHub link resolution through forge search (G9 C7), matched on number
    /// and kind. Runs off the socket (suspends, never blocks); nil means the card
    /// degrades to the metadata link card.
    private func lookupGitHub(_ parsed: GitHubURL) async -> GitHubLinkInfo? {
        guard let agent = store.agent,
            let workspaceId = agent.workspaceId,
            let descriptor = session.workspaceDirectory.workspace(id: workspaceId)
        else { return nil }
        let query: String
        switch parsed.kind {
        case .pull(let number), .issue(let number):
            query = "#\(number)"
        default:
            return nil
        }
        let kinds: [ForgeSearchItem.Kind] = [.changeRequest, .issue]
        guard
            let result = await session.forgeSearch.search(
                cwd: descriptor.projectRootPath, query: query, kinds: kinds, limit: 5)
        else { return nil }
        for item in result.items {
            // Two cases, not one with a shared `where`: a `where` binds only to the last pattern,
            // so any pull request result would have matched a pull link whatever its number.
            switch (parsed.kind, item.kind) {
            case (.pull(let number), .changeRequest) where item.number == number:
                return GitHubLinkInfo(title: item.title, state: item.state, labels: item.labels)
            case (.issue(let number), .issue) where item.number == number:
                return GitHubLinkInfo(title: item.title, state: item.state, labels: item.labels)
            default:
                break
            }
        }
        return nil
    }

    // MARK: Media link condition (G2 §12)

    /// The host session can switch direct ↔ relay on reconnect: refresh the derived
    /// condition on every connection change. One write per change, never per frame;
    /// path changes arrive through the monitor and refresh the same way.
    private func startConnectionRefresh() {
        let session = self.session
        mirrorTasks.append(
            Task { @MainActor [weak self] in
                for await _ in Observations({ session.connection }) {
                    guard let self else { return }
                    self.refreshLinkCondition(
                        interface: self.pathMonitor?.interface ?? .wifi,
                        constrained: self.pathMonitor?.constrained ?? false,
                        offline: self.pathMonitor?.offline ?? false)
                }
            })
    }

    private func startMediaLinkUpdates() {
        let monitor = NetworkPathMonitor()
        monitor.onChange = { [weak self] interface, constrained, _, offline in
            guard let self else { return }
            self.refreshLinkCondition(
                interface: interface, constrained: constrained, offline: offline)
        }
        pathMonitor = monitor
        refreshLinkCondition(
            interface: monitor.interface, constrained: monitor.constrained,
            offline: monitor.offline)
    }

    private func refreshLinkCondition(
        interface: NetworkPathMonitor.Interface, constrained: Bool, offline: Bool
    ) {
        let linkInterface: MediaLinkCondition.Interface
        switch interface {
        case .wifi: linkInterface = .wifi
        case .cellular: linkInterface = .cellular
        case .wired: linkInterface = .wired
        case .other: linkInterface = .other
        }
        richActions.linkCondition = MediaLinkCondition(
            interface: linkInterface, offline: offline)
    }

    // MARK: Turn actions

    /// The current availability value, O(1) in agent capabilities and host features.
    var turnActionAvailability: TurnActionAvailability {
        let choices = rewindMenuScopes
        let canFork = session.isForkContextSupportedByHost && onForkAgent != nil
        return TurnActionAvailability(
            rewindChoices: choices,
            canForkInFlight: canFork,
            // Our fork only pins a cursor boundary, which needs the host's cursor feature.
            canForkAtBoundary: canFork
                && session.serverInfo?.hasFeature("agentForkContextCursor") == true,
            canForkWorkspace: canFork && session.workspaceDirectory.supportsWorkspaceCreate,
            rewindInFlight: rewindInFlight)
    }

    /// Publishes the value and follows the three inputs that can change it: the host features,
    /// this agent's snapshot (capabilities), and the workspace directory's create support. One
    /// task per controller; changes are rare, so this costs nothing per scroll frame or keystroke.
    private func startAvailabilityTracking() {
        guard availabilityTask == nil else { return }
        // The loop reads the two stores, never `self`: a closed screen must deallocate, and the
        // task is owned by it (cancelled in `deinit`).
        let session = self.session
        let store = self.store
        availabilityTask = Task { @MainActor [weak self] in
            let inputs = Observations {
                (
                    session.serverInfo, store.agent,
                    session.workspaceDirectory.supportsWorkspaceCreate
                )
            }
            for await _ in inputs {
                guard let self else { return }
                self.refreshAvailability()
            }
        }
    }

    func refreshAvailability() {
        let next = turnActionAvailability
        if actions.availability != next { actions.availability = next }
    }

    // MARK: Toast

    /// One line, through the shell's toast center (R4). No per-view toast state.
    func showToast(
        _ text: String, systemImage: String? = nil, undo: (() -> Void)? = nil
    ) {
        toastCenter?.show(text, systemImage: systemImage, undo: undo)
    }

    // MARK: Capabilities

    /// Scopes the rewind menu shows: host feature gate + the provider's advertised flags, verbatim.
    var rewindMenuScopes: [RewindScope] {
        guard session.isRewindSupportedByHost else { return [] }
        return store.rewindCapabilities.menu
    }

    // MARK: Header

    func beginRename() {
        renameText = store.agent?.title ?? ""
        renamingAgent = true
    }

    func commitRename() {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        Task { await store.rename(to: trimmed) }
    }

    func copyAgentId() {
        Clipboard.copy(store.agentId)
        Haptics.light()
        showToast("Agent ID copied")
    }

    /// `Copy resume command` (upstream `workspace-screen.tsx` `handleCopyResumeCommand`): the
    /// provider's own CLI command for this session. Says which piece is missing, like upstream.
    func copyResumeCommand() {
        guard let agent = store.agent else {
            showToast("Resume ID not available")
            return
        }
        agent.copyResumeCommand(in: toastCenter)
    }

    /// `Stop agent` (upstream composer `cancelComposerAgent` → `cancelAgent`): stops the running
    /// turn from the title menu, not only from the Send button.
    func stopAgent() {
        Haptics.light()
        Task {
            await store.cancel()
            if let error = store.actionError { showToast(error) }
        }
    }

    /// Archive at once when idle; while running, ask first (the existing confirmation text).
    func archiveAgent() {
        if store.isRunning {
            archiveConfirm = true
            return
        }
        Haptics.light()
        Task { await archiveNow() }
    }

    func archiveNow() async {
        let agentId = store.agentId
        await store.archive()
        // `archive()` reports a failure only through `actionError` (and returns silently with no
        // client): the snapshot carries `archivedAt` only when the daemon archived it.
        guard store.agent?.archivedAt != nil else {
            showToast(store.actionError ?? "Couldn't archive the agent.")
            return
        }
        await session.refreshAgents()
        showToast("Agent archived", undo: { [weak self] in
            guard let self else { return }
            Task {
                _ = await self.session.agentLifecycle.unarchive(agentId: agentId)
                await self.session.refreshAgents()
            }
        })
    }

    // MARK: Keyboard

    /// Escape (upstream `agent-interrupt`, `packages/app/src/composer/index.tsx:595-600`).
    ///
    /// The full-screen editor leaves first (upstream `composer/input/fullscreen-exit.ts`: an
    /// overlay claims Escape before app shortcuts). Then dictation cancels if it is recording,
    /// without touching the turn (upstream tries `dictation-cancel` first and only returns false
    /// when nothing is recording). Only then does Escape interrupt a running turn, and only when
    /// the host is connected and no cancellation is already in flight.
    ///
    /// Returns true when it consumed the key; false lets the shell close an open surface with it.
    /// A filled draft is untouched: the old empty-draft gate was removed in `fc86ce2a5`, and the
    /// interrupt works whether or not the composer is focused.
    func handleEscape() -> Bool {
        if showFullScreenComposer {
            showFullScreenComposer = false
            return true
        }
        if dictation.isListening || dictation.isStarting {
            // Upstream's `dictation-cancel` (`state.ts:204-208` -> `cancelDictation`,
            // `use-dictation.ts:317-348`) discards the streamed partial and keeps the text that
            // was typed before recording. `stop(keepingDraft: true)` is the *accept* verb and
            // would commit the partial into the draft; `cancel()` restores `sessionBase`.
            dictation.cancel()
            return true
        }
        guard store.isRunning, !interruptInFlight else { return false }
        guard case .connected = session.connection else { return false }
        interruptInFlight = true
        let store = self.store
        Task { [weak self] in
            await store.cancel()
            self?.interruptInFlight = false
        }
        return true
    }

    func newAgent(draft: String) {
        onNewAgent?(draft)
    }

    func openFileViewer(at path: String, line: FileLineTarget? = nil) {
        openFileLine = line
        openFilePath = path
    }

    /// Reveal in Files (cb5bcb5a60): resolves the link first, so a file the host no longer has
    /// says "No file found" instead of opening the panel on nothing.
    func revealFileInFiles(_ path: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard await self.fileLinkExists(path) else {
                self.showToast("No file found")
                return
            }
            self.onRevealInFiles?(path)
        }
    }

    /// Share a chat file link through the same socket read and share sheet the file viewer uses.
    func shareFile(_ path: String) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard let descriptor = self.fileLinkWorkspace() else {
                self.showToast("No file found")
                return
            }
            guard await self.fileLinkExists(path) else {
                self.showToast("No file found")
                return
            }
            let checkout = self.session.checkout(for: descriptor)
            let name = WorkspaceFileFormat.lastComponent(path)
            do {
                let url = try await WorkspaceShare.prepare(checkout, path: path, name: name)
                self.shareFileItem = FileLinkShareItem(url: url, name: name)
            } catch {
                self.showToast("Couldn't share that file.")
            }
        }
    }

    /// The workspace a file link resolves in: the open agent's checkout.
    private func fileLinkWorkspace() -> WorkspaceDescriptor? {
        guard let workspaceId = store.agent?.workspaceId else { return nil }
        return session.workspaceDirectory.workspace(id: workspaceId)
    }

    /// Whether the daemon lists the path in its parent directory. One listing, never a read of
    /// the file itself, so a huge file still resolves instantly.
    private func fileLinkExists(_ path: String) async -> Bool {
        guard let descriptor = fileLinkWorkspace() else { return false }
        let files = session.checkout(for: descriptor).files
        let name = WorkspaceFileFormat.lastComponent(path)
        guard !name.isEmpty else { return true }
        let parent = WorkspaceFileFormat.containingDirectory(path)
        guard let entries = try? await files.entries(at: parent.isEmpty ? nil : parent)
        else { return false }
        return entries.contains { $0.name == name }
    }

    /// This turn's edit/write calls for `path`, in order, for the turn changes card
    /// (G6 C11): the concatenated unified diffs, or the combined old-to-new when the
    /// calls carry old/new. O(turn rows) on tap — never per frame. Falls back to the
    /// file viewer when the turn never touched the path.
    func openDiff(turnID: String, path: String) {
        guard let turn = store.turns.first(where: { $0.id == turnID }) else {
            openFileViewer(at: path)
            return
        }
        var diffs: [String] = []
        var firstOld: String?
        var lastNew: String?
        for segment in turn.segments {
            guard case .work(let group) = segment else { continue }
            for row in group.rows {
                guard case .toolCall(let call) = row.item else { continue }
                switch call.detail {
                case .edit(let edited, let old, let new, let diff) where edited == path:
                    if let diff, !diff.isEmpty { diffs.append(diff) }
                    if firstOld == nil { firstOld = old }
                    if new != nil { lastNew = new }
                case .write(let written, let content) where written == path:
                    lastNew = content
                default:
                    break
                }
            }
        }
        guard !diffs.isEmpty || firstOld != nil || lastNew != nil else {
            openFileViewer(at: path)
            return
        }
        let concatenated = diffs.joined(separator: "\n")
        diffDocument = ClaudeDiffDocument(
            path: path,
            unifiedDiff: concatenated.isEmpty ? nil : concatenated,
            old: firstOld,
            new: lastNew)
    }

    /// Jumps the transcript to a media-sheet item's turn (G12 C15): the sheet closes,
    /// follow disengages, and the existing scroll jump lands on the row.
    func openMediaItem(_ item: ConversationMediaItem) {
        // Navigation: no haptic (Haptics §3).
        sheet = nil
        isFollowing = false
        pendingJump = TranscriptJump(id: "row:\(item.seqEnd)")
    }

    // MARK: Jumps

    /// A rail tick or a sheet row: a loaded prompt is scrolled to now; an unloaded one fetches
    /// just its window first. The transcript performs the scroll (`pendingJump`).
    func jumpToPrompt(_ seq: Int) {
        isFollowing = false
        Task { [weak self] in
            guard let self else { return }
            guard let rowId = await self.store.jump(toPromptSeq: seq) else {
                PaseoPerf.mark("jump.fetchFailed")
                return
            }
            // The sheet closes only once the jump has landed; a failure keeps it open.
            self.sheet = nil
            self.pendingJump = TranscriptJump(id: rowId)
        }
    }

    // MARK: Image loading

    /// Set by `ChatScreen` from `@Environment(\.openURL)`.
    var openURLFromEnvironment: ((URL) -> Void)?

    /// Focuses the composer (caret at its end). Wired by `ChatInputWiring` from the composer's
    /// focus binding; nil until that view appears. CH29: a tapped prose command link inserts the
    /// token and focuses, as upstream's `ComposerEditingSession.insertCommand` does.
    var focusComposer: (() -> Void)?

    /// The scale of the screen this conversation is on, injected by `ChatScreen` from
    /// `@Environment(\.displayScale)`.
    var displayScale: CGFloat = 2

    /// The width of the conversation's window in points, written by `ChatInputWiring` from the
    /// view's geometry. Ignored by observation: it is read only when an image decodes, and a
    /// resize must not re-evaluate anything.
    @ObservationIgnored var contentWidth: CGFloat = 0

    /// A phone's width in points, for the rare case where the view has not been measured yet
    /// (an image requested before the first layout pass, previews).
    static let fallbackScreenWidth: CGFloat = 430

    // MARK: Outline and end-of-transcript requests

    /// What the outline depends on. A streamed token changes none of it: prompts only come and go
    /// with whole turns (a send, a page of history, a rewind) or with the daemon's index.
    struct OutlineMemoKey: Equatable {
        var indexed: Bool
        var epoch: String
        var count: Int
        var firstId: String?
        var lastId: String?
        var lastPromptSeq: Int?
    }

    /// The fallback outline, memoized on the timeline it was built from (W8): the transcript
    /// reads `outlineItems` on every body pass — including once per streamed token — and the
    /// fallback maps every turn. The same (epoch, rows version) answers the cached list; any
    /// row change rebuilds it once. Ignored by observation (like `mediaIndexStorage`): the
    /// memo is written while a body reads it, and must never notify on its own (M05).
    @ObservationIgnored var outlineMemoKey: OutlineMemoKey?
    @ObservationIgnored var outlineMemoItems: [ChatOutlineItem] = []

    /// Bumped when the composer focuses: a *wish* to be at the end. The transcript glides only
    /// when the reader is within a screen of it; further up, the reading position wins and
    /// "Back to the end" offers the way back (H2 §2).
    var endScrollRequest = 0
    /// Bumped by "Back to the end": always goes, whatever the distance (H2 §2).
    var jumpToEndRequest = 0
    /// A send asks the transcript to go to the end and keep following (upstream `message-sent` request).
    var sendEndRequest = 0
    /// Bumped when the transcript is tapped: the composer drops focus (it owns the field).
    var dismissKeyboardRequest = 0

    // MARK: Environment

    /// The system's Reduce Motion, injected by `ChatOpenURLWiring`. Still a mirror because
    /// `TranscriptEngine` (UIKit scroll compensation) has no environment: its animation choice
    /// reads this value. Views use their own `@Environment(\.accessibilityReduceMotion)`.
    var reduceMotion = false

    /// The intercepted openURL action: `paseo-file` links open the workspace file viewer
    /// (absolute paths made workspace-relative); everything else falls through to the host.
    func fileLinkAction(host: OpenURLAction) -> OpenURLAction {
        OpenURLAction { [weak self] url in
            guard let self else { return .systemAction }
            // Prose hands non-link interactions back as `claude-markdown://presentation/…`
            // (SwiftUI `Text` links go through here, the UITextView path decodes them itself).
            // Without this an inline image tap reached the system and did nothing.
            if let action = MarkdownAction.decodePresentationURL(url) {
                self.handleMarkdown(action)
                return .handled
            }
            if let target = FilePathLinks.target(from: url) {
                self.openFileViewer(
                    at: self.fileLinkDisplayPath(target.path), line: target.line)
                return .handled
            }
            host(url)
            return .handled
        }
    }

    /// A paseo-file target as the viewer wants it: leading `@` stripped; absolute paths under the
    /// agent's workspace become workspace-relative.
    func fileLinkDisplayPath(_ raw: String) -> String {
        let stripped = raw.hasPrefix("@") ? String(raw.dropFirst()) : raw
        guard stripped.hasPrefix("/"),
            let workspaceId = store.agent?.workspaceId,
            let workspace = session.workspaceDirectory.workspace(id: workspaceId)
        else { return stripped }
        return WorkspaceFileFormat.relativePath(stripped, cwd: workspace.cwd)
    }
}
#endif
