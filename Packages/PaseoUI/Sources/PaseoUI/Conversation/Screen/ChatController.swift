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
    private let imageCache: NSCache<NSString, UIImage> = {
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
        self.actions = ChatActions(store: store)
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

    private func syncInlineReferences() {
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

    private func refreshAvailability() {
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
        Haptics.selection()
        sheet = nil
        isFollowing = false
        pendingJump = TranscriptJump(id: "row:\(item.seqEnd)")
    }

    // MARK: Find

    func openFind(anchor: String?) {
        Haptics.selection()
        guard !find.isOpen else { return }
        find.anchor = anchor
        withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
            find.isOpen = true
        }
    }

    func closeFind() {
        Haptics.selection()
        withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
            find.isOpen = false
        }
        find.reset()
        store.search.clear()
    }

    /// The match currently on screen; nil when the results are empty.
    var findLocation: AgentTimelineSearchRequest.Location? {
        let locations = store.search.locations
        guard find.index < locations.count else { return nil }
        return locations[find.index]
    }

    /// Steps to the next or previous match and wraps at both ends (upstream `chat-find/model.ts`
    /// `navigate`: `(index + length) % length`). Stepping is reading, so the tail is let go.
    func stepFind(_ delta: Int) {
        let count = store.search.locations.count
        guard count > 0 else { return }
        find.index = FindNavigation.wrapped(find.index, delta: delta, count: count)
        requestFindScroll(backward: delta < 0)
    }

    /// Asks the transcript to bring the current match into view. A repeat of the same match (one
    /// result, or a step after the reader scrolled away) scrolls again.
    func requestFindScroll(backward: Bool = false) {
        guard let location = findLocation else { return }
        if isFollowing { isFollowing = false }
        find.jump = FindJump(seq: location.seq, role: location.role, backward: backward)
    }

    func flash(_ seq: Int) {
        find.flash = seq
        let captured = seq
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if find.flash == captured { find.flash = nil }
        }
    }

    func scheduleSearch(_ query: String) {
        find.task?.cancel()
        find.task = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            store.search.clear()
            return
        }
        find.task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            await self.store.search.search(trimmed)
            self.find.index = 0
            self.requestFindScroll()
        }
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
            self.pendingJump = TranscriptJump(id: rowId)
        }
    }

    // MARK: Rewind

    /// Runs the confirmed rewind. One confirm in flight at a time; the rewind items stay locked
    /// until it settles (upstream `use-rewind-agent-mutation.ts`, `rewind-menu.tsx`).
    func performPendingRewind(_ rewind: PendingRewind) {
        guard !rewindInFlight else { return }
        rewindInFlight = true
        refreshAvailability()
        // Read before the rewind truncates the timeline (upstream passes the message text).
        let rewoundText = userMessageText(messageId: rewind.messageId)
        Task { [weak self] in
            guard let self else { return }
            let failure = await self.store.rewind(toMessageId: rewind.messageId, scope: rewind.scope)
            self.rewindInFlight = false
            self.refreshAvailability()
            if let failure {
                self.showToast(failure)
            } else {
                // Upstream composer-restore.tsx:17-25 and use-rewind-agent-mutation.ts:52-55:
                // a conversation rewind puts the rewound text back into an empty composer.
                let rewritesConversation = rewind.scope == .conversation || rewind.scope == .both
                if rewritesConversation, self.store.draft.isEmpty, let rewoundText {
                    self.store.draft = rewoundText
                }
                // The timeline is truncated away from the rewound point; resume tail-follow.
                self.anchoringToAnswer = false
                self.isFollowing = true
            }
        }
    }

    /// The text of the user message `messageId`, from the timeline as it stands.
    private func userMessageText(messageId: String) -> String? {
        for row in store.timeline.rows {
            if case .userMessage(let message) = row.item, message.messageId == messageId {
                return message.text
            }
        }
        return nil
    }

    // MARK: Fork

    /// Forks into the chosen target and opens the new agent.
    func forkInto(_ target: ClaudeForkTarget, boundary: Int?) async {
        switch target {
        case .tab:
            await openForkedAgent(
                await store.forkConversation(fromBoundarySeq: boundary), toast: "Forked")
        case .workspace:
            guard let workspaceId = await createForkWorkspace() else { return }
            await openForkedAgent(
                await store.forkConversation(fromBoundarySeq: boundary, into: workspaceId),
                toast: "Forked")
        }
    }

    /// Creates the workspace "Fork in a new workspace" lands in, through the sidebar's create path.
    func createForkWorkspace() async -> String? {
        let directory = session.workspaceDirectory
        guard let agent = store.agent, let workspaceId = agent.workspaceId,
            let workspace = directory.workspace(id: workspaceId),
            let project = directory.projects.first(where: { $0.projectId == workspace.projectId })
        else {
            showToast("This agent is not in a workspace.")
            return nil
        }
        if !directory.supportsWorkspaceCreate {
            showToast("This host can't create worktree workspaces.")
            return nil
        }
        let base = forkBaseBranch(in: project)
        let branch = "workspace-\(Int(Date.now.timeIntervalSince1970))"
        let created = await directory.createWorkspace(
            in: project,
            source: .branchOff(
                baseRef: base.hasPrefix("refs/") ? base : "refs/heads/\(base)",
                branchName: branch, worktreeSlug: branch))
        guard let created else {
            if let failure = directory.actionError { showToast(failure) }
            return nil
        }
        return created.id
    }

    /// The branch a fork's worktree cuts from: the project's local checkout, else any branch.
    func forkBaseBranch(in project: WorkspaceProjectDescriptor) -> String {
        let workspaces = session.workspaceDirectory.workspaces.filter {
            $0.projectId == project.projectId
        }
        if let branch = workspaces.first(where: { $0.workspaceKind != .worktree && $0.branch != nil })?
            .branch
        {
            return branch
        }
        return workspaces.compactMap(\.branch).first ?? "main"
    }

    /// The tail every fork shares: surface the failure, refresh the sidebar, say what happened,
    /// open the new agent. An optional `draft` seeds its composer.
    func openForkedAgent(
        _ result: (agentId: String?, error: String?), toast: String, draft: String? = nil
    ) async {
        if let failure = result.error {
            showToast(failure)
            return
        }
        guard let newId = result.agentId else { return }
        await session.refreshAgents()
        if let draft { session.conversation(for: newId).draft = draft }
        showToast(toast)
        onForkAgent?(newId)
    }

    // MARK: Send

    var trimmedDraft: String {
        store.draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A send puts the reader back at the end and the transcript follows the reply as it streams.
    /// Upstream `agent-stream/bottom-anchor-controller.ts`: a `message-sent` request is
    /// `sticky-bottom` (`deriveModeForLocalRequest`), and a user scroll detaches it (`beginUserScroll`)
    /// until a gesture ends at the end (`endUserScroll`). The old top-anchored runway is not used.
    private func stickToEndForSend() {
        if anchoringToAnswer { anchoringToAnswer = false }
        if !isFollowing { isFollowing = true }
        sendEndRequest += 1
    }

    /// Called by the composer after it has checked `canSend`. Behaviour is the send button's
    /// (steer/queue/interrupt) choice.
    func send(behavior: String? = nil, attachments: [AgentAttachment]) {
        dictation.stop(keepingDraft: true)
        // A client slash command is never a message: run it instead of sending it.
        if runClientSlashCommandIfNeeded(attachments: attachments) { return }
        DraftStore.shared.markSent(DraftKey.agent(store.agentId))
        stickToEndForSend()
        Haptics.send()
        // Capture the text before the hop: the store clears the draft as it sends.
        let text = trimmedDraft
        // This device's images ride into the user bubble under the send's id: seed
        // memory now (the pending bubble renders before the network answers) and
        // persist thumbnails off main only if the daemon accepts the send. Another
        // device's bubbles — and evicted entries — have nothing and show nothing.
        let trayImages = attachmentStore.items(for: store.agentId).filter(\.isImage)
        // Capture the review scopes before the hop too: the user may remove the pill while the
        // request is in flight, and the sent review still has to clear its drafts.
        let reviewKeys = Set(
            attachmentStore.items(for: store.agentId).compactMap(\.reviewDraftKey))
        let sendId = UUID().uuidString
        UserImageCache.shared.seed(trayImages.compactMap(\.thumbnail), for: sendId)
        Task { [weak self] in
            guard let self else { return }
            let accepted = await self.store.sendWithAttachments(
                text, attachments: attachments, behavior: behavior, clientId: sendId)
            if accepted != nil {
                UserImageCache.shared.persist(trayImages.map(\.data), for: sendId)
                self.attachmentStore.consumeDoneAttachments(
                    for: self.store.agentId, sendingReviewKeys: reviewKeys)
            } else {
                // Refused or failed: the pending bubble rolls back, so forget the send.
                UserImageCache.shared.discard(sendId)
                self.attachmentStore.resetReviewSuppression(for: self.store.agentId)
            }
        }
    }

    // MARK: Queue

    var isQueueNonEmpty: Bool {
        if supportsHostQueue {
            // A local queue written by a build that predates the host queue stays on disk. It is
            // never uploaded into the host queue; see `flushQueuedMessage`. This lane leaves it
            // invisible; a follow-up can surface it as a local-only group so it can be edited or
            // sent again (tracked in docs/parity/UPSTREAM.md).
            return !session.agentQueue.queue(for: store.agentId).items.isEmpty
        }
        return !composerQueue.queue(for: store.agentId).isEmpty
    }

    /// Whether the composer draws the queue area. A failed load shows the retry row even when no
    /// rows have arrived; `isQueueNonEmpty` stays about rows the queue can send.
    var showsQueue: Bool {
        guard supportsHostQueue else {
            return !composerQueue.queue(for: store.agentId).isEmpty
        }
        let state = session.agentQueue.queue(for: store.agentId)
        if case .failed = state.status { return true }
        return !state.items.isEmpty
    }

    /// The host owns the queue when it advertises `features.agentMessageQueue` (daemon 0.18.2+).
    /// On an older host the client-only `MessageQueue` keeps its existing behaviour.
    var supportsHostQueue: Bool { session.agentQueue.isSupported }

    /// Long-press on the send button: holds the draft back until the running turn ends. The
    /// message keeps the attachments that are ready to send (uploaded files and forge picks);
    /// a pill still decoding or uploading stays in the tray and is not queued, as upstream's
    /// queue captures only the outgoing attachments (`actions.ts:236-262`).
    func queueDraft(attachments: [ComposerAttachmentItem]) {
        let text = trimmedDraft
        let ready = attachments.compactMap { item -> AgentAttachment? in
            switch item.phase {
            case .done(let file): .uploadedFile(file)
            case .attached(let attachment): attachment
            case .decoding, .pending, .uploading, .failed: nil
            }
        }
        // A command queued by long-press runs now, exactly as it would on a tap (upstream
        // `handleQueue` resolves the same way). It is not held in the queue.
        if runClientSlashCommandIfNeeded(attachments: ready) { return }
        guard !text.isEmpty || !ready.isEmpty else { return }
        if supportsHostQueue {
            // The host persists the row, so every client sees it and it survives a restart. The
            // local queue is not used on a supporting host.
            Task { [weak self] in
                guard let self else { return }
                let agentId = self.store.agentId
                // Subscribe before enqueuing so the host's `agent.queue.update` has somewhere to
                // land; a row queued before the first sync would otherwise wait for a reopen.
                if self.session.agentQueue.queue(for: agentId).status != .ready {
                    await self.session.agentQueue.activate(agentId: agentId)
                }
                let accepted = await self.store.enqueueOnHost(text, attachments: ready)
                guard accepted else { return }
                self.attachmentStore.consumeDoneAttachments(for: agentId)
                Haptics.medium()
            }
            return
        }
        composerQueue.mutate(store.agentId) { _ = $0.enqueue(text, attachments: ready) }
        store.draft = ""
        // The queued pills leave the tray with the message that carries them.
        attachmentStore.consumeDoneAttachments(for: store.agentId)
        Haptics.medium()
    }

    /// A turn ended: dequeue the head and send it, with the attachments it was queued with.
    /// `steer` because the agent can start a turn of its own in that same idle moment (a
    /// wake-up after background work); steering folds the message into that turn instead of
    /// interrupting it, and with no turn running the daemon starts a normal one.
    /// `Upstream: packages/app/src/runtime/host-runtime.ts:2888-2926`.
    func flushQueuedMessage() {
        // On a supporting host the queue lives there; a stale local queue from an older build is
        // never flushed into it (and never uploaded).
        guard !supportsHostQueue else { return }
        var next: MessageQueue.QueuedMessage?
        composerQueue.mutate(store.agentId) { next = $0.dequeueNext(isIdle: true) }
        guard let next else { return }
        stickToEndForSend()
        Task { [weak self] in
            guard let self else { return }
            let accepted = await self.store.sendWithAttachments(
                next.text, attachments: next.attachments, behavior: "steer",
                restoringDraftOnFailure: false)
            // The head was dequeued before the send. A send that does not land puts it back at
            // the front, so an offline or rejected flush never drops the message (upstream
            // re-queues it: `composer/actions.ts:308-334`).
            self.composerQueue.mutate(self.store.agentId) {
                if accepted == nil { $0.restore(next) }
                $0.finishSending()
            }
        }
    }

    /// Moves a queued message back into the draft (replacing it, or appending on a new line),
    /// and puts its attachments back in the tray.
    /// Returns true so the composer can focus its field.
    func editQueuedMessage(_ message: MessageQueue.QueuedMessage) -> Bool {
        var taken: MessageQueue.QueuedMessage?
        composerQueue.mutate(store.agentId) { taken = $0.take(message.id) }
        guard let taken else { return false }
        if !taken.text.isEmpty {
            if store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                store.draft = taken.text
            } else {
                store.draft += "\n" + taken.text
            }
        }
        attachmentStore.addReturned(
            taken.attachments.map(DraftAttachment.init), for: store.agentId)
        return true
    }

    /// Immediate steer of a queued message, cutting the line. The message leaves the queue
    /// before the send; a send that does not land puts it back at the front, so a failure never
    /// drops it. Upstream re-queues the item on failure
    /// (`composer/actions.ts:308-334`). The rollback does not touch the draft, which may hold
    /// the reader's own unsent text.
    func sendQueuedNow(_ message: MessageQueue.QueuedMessage) {
        var taken: MessageQueue.QueuedMessage?
        composerQueue.mutate(store.agentId) { taken = $0.take(message.id) }
        guard let taken else { return }
        stickToEndForSend()
        Haptics.send()
        Task { [weak self] in
            guard let self else { return }
            let accepted = await self.store.sendWithAttachments(
                taken.text, attachments: taken.attachments, restoringDraftOnFailure: false)
            if accepted == nil {
                self.composerQueue.mutate(self.store.agentId) { $0.restore(taken) }
            }
        }
    }

    // MARK: Host queue

    /// Withdraws a host-held row and puts its text — and its attachments as references to the
    /// files the host already holds — back into the composer. Returns true so the composer can
    /// focus its field. A row the host is already dispatching stays where it is.
    func editHostQueuedMessage(_ message: QueuedAgentMessage) async -> Bool {
        let outcome = await session.agentQueue.withdraw(
            agentId: store.agentId, messageId: message.id)
        guard let outcome else {
            showToast("Message is already sending")
            return false
        }
        switch outcome {
        case .withdrawn(let item):
            let restored = item ?? message
            if !restored.text.isEmpty {
                if store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    store.draft = restored.text
                } else {
                    store.draft += "\n" + restored.text
                }
            }
            attachmentStore.addReturned(
                (restored.attachments ?? []).map(DraftAttachment.init), for: store.agentId)
            return true
        case .notWithdrawn(let reason):
            if reason != "not_found" { showToast("Message is already sending") }
            return false
        case .failed(let error):
            showToast(error)
            return false
        }
    }

    /// Send now on a host-held row: asks the host to promote it. Only the steer setting steers;
    /// queue and interrupt both interrupt, as upstream's `sendQueuedMessageNow`.
    func sendHostQueuedNow(_ message: QueuedAgentMessage, behavior: String) async {
        let result = await session.agentQueue.promote(
            agentId: store.agentId, messageId: message.id,
            activeTurnBehavior: behavior == "steer" ? "steer" : "interrupt")
        guard let result else {
            showToast("Message is already sending")
            return
        }
        switch result {
        case .promoted:
            stickToEndForSend()
            Haptics.send()
        case .notPromoted(let reason):
            if reason == nil { showToast("Message is already sending") }
        case .failed(let error):
            showToast(error)
        }
    }

    /// Removes a host-held row without restoring it.
    func removeHostQueuedMessage(_ message: QueuedAgentMessage) async {
        let outcome = await session.agentQueue.withdraw(
            agentId: store.agentId, messageId: message.id)
        guard let outcome else {
            showToast("Message is already sending")
            return
        }
        switch outcome {
        case .withdrawn:
            Haptics.light()
        case .notWithdrawn(let reason):
            if reason != "not_found" { showToast("Message is already sending") }
        case .failed(let error):
            showToast(error)
        }
    }

    // MARK: Saved drafts

    /// Restores the persisted draft when the conversation opens (R1.A): the text and the
    /// attachments that were in the tray, from the same store the draft screen writes to.
    /// `Upstream: packages/app/src/composer/draft/input-draft.ts:240-255`.
    func seedSavedDraft() {
        guard
            let saved = DraftStore.shared.input(for: DraftKey.agent(store.agentId))
        else { return }
        if store.draft.isEmpty, !saved.text.isEmpty {
            store.draft = saved.text
        }
        attachmentStore.restore(saved.attachments, for: store.agentId)
    }

    /// Every keystroke goes to the draft store; the store coalesces the writes (200 ms) and
    /// flushes on background, so no debounce timer lives here any more (R1.A).
    func scheduleDraftSave(_ value: String) {
        DraftStore.shared.editText(value, for: DraftKey.agent(store.agentId))
    }

    // MARK: Slash

    /// Loads the agent's slash commands once per appearance. The store caches them per agent.
    func loadSlashCommands() async {
        guard slashState == .idle else { return }
        slashState = .loading
        let loaded = await session.hostSettings.loadCommands(for: store.agentId)
        slashCommands = loaded
        slashError = session.hostSettings.commandError(for: store.agentId)
        slashState = .ready
        // CH29: the command list is half of the prose link context.
        syncInlineReferences()
    }

    /// The query while the draft is exactly one slash-command token, else nil.
    func slashQuery(in text: String) -> String? {
        ComposerSlash.query(in: text)
    }

    /// The menu's rows: the client commands first, then the daemon's, with a client command's
    /// claimed name or alias hiding a daemon command of the same name (upstream's built-in
    /// source wins the collision).
    func filteredSlashCommands(for query: String?) -> [AgentSlashCommand] {
        let client = ClientSlashCommand.matching(query).map(\.menuRow)
        let claimed = ClientSlashCommand.claimedNames
        let daemon = slashCommands.filter { !claimed.contains($0.name) }
        guard let query, !query.isEmpty else {
            // Upstream: with nothing but Paseo's own actions to list, an empty query lists
            // nothing and waits for a search (`filterAndRankCommandAutocompleteEntries`). The
            // empty status row then tells the reader there is nothing to show.
            return daemon.isEmpty ? [] : client + daemon
        }
        let lowered = query.lowercased()
        return client + daemon.filter { $0.name.lowercased().hasPrefix(lowered) }
    }

    /// A command typed exactly into the composer, run before a send or a queue. Returns true when
    /// the draft was a command and the caller must not send or queue it.
    /// `Upstream: client-slash-commands/index.ts:46-62` and `composer/index.tsx:1866,2137`.
    @discardableResult
    func runClientSlashCommandIfNeeded(attachments: [AgentAttachment]) -> Bool {
        guard
            let command = ClientSlashCommand.resolve(
                in: store.draft, hasAttachments: !attachments.isEmpty)
        else { return false }
        return runClientSlashCommand(command)
    }

    /// A tap on a client command in the slash menu. Upstream runs an immediate command on
    /// autocomplete selection, without the attachment check the send path makes
    /// (`use-agent-autocomplete.ts:689-717`).
    @discardableResult
    func runClientSlashCommand(named name: String) -> Bool {
        guard let command = ClientSlashCommand.all.first(where: { $0.name == name })
        else { return false }
        return runClientSlashCommand(command)
    }

    /// Runs a command: the draft and its ready attachments are spent, then the agent is
    /// archived. `/clear` retargets the shell to a fresh draft built from the agent's own setup
    /// first, so the draft is on screen when the agent leaves the list
    /// (`Upstream: agent-panel.tsx:1713-1738`). `/exit` archives without the running-turn
    /// confirmation: the command is the confirmation.
    @discardableResult
    private func runClientSlashCommand(_ command: ClientSlashCommand) -> Bool {
        if command == .replaceAgentWithDraft,
            onReplaceAgentWithDraft == nil || store.agent == nil
        {
            return false
        }
        dictation.stop(keepingDraft: true)
        store.draft = ""
        DraftStore.shared.markSent(DraftKey.agent(store.agentId))
        // A command spends the composer wholesale, pills still decoding or uploading included
        // (`Upstream: runClientSlashCommand` sets `selectedAttachments` to `[]`). Leaving them
        // would keep uploading against an agent about to be archived and bring them back on undo.
        attachmentStore.clearAll(for: store.agentId, store: store)
        Haptics.light()
        if command == .replaceAgentWithDraft, let agent = store.agent {
            onReplaceAgentWithDraft?(agent)
        }
        // The screen may already be replaced by the fresh draft: the task keeps the controller
        // alive until the archive finishes.
        Task { await archiveNow() }
        return true
    }

    /// The full token (`/code-review`) when a prose link's destination is exactly a loaded
    /// command, else nil (upstream `matchCommandLink`: root-relative, complete name).
    private func slashCommandToken(for url: URL) -> String? {
        let raw = url.absoluteString
        guard raw.hasPrefix("/") else { return nil }
        return slashCommands.contains(where: { "/" + $0.name == raw }) ? raw : nil
    }

    /// Inserts a command link's token into the draft (upstream `CommandHints.insert`); the
    /// slash menu sets the same token. Whatever the user had typed is kept, and the composer
    /// takes focus so typing can continue (upstream `insertCommand`).
    private func insertSlashCommand(_ token: String) {
        let command = token.hasPrefix("/") ? token : "/" + token
        let current = store.draft
        // Upstream: a separating space only when the draft has text that does not already end in
        // whitespace; a whitespace-only draft is kept rather than trimmed.
        let separator = current.isEmpty || current.last?.isWhitespace == true ? "" : " "
        store.draft = current + separator + command + " "
        focusComposer?()
    }

    /// The composer's placeholder: the generic upstream string, in both modes.
    var composerPrompt: String {
        // Upstream `composer.placeholders.mobile` (en.ts:117).
        "Message, @files, /commands"
    }

    // MARK: Mentions

    /// The open workspace's checkout (same pattern as the inline image loader).
    var mentionCheckout: CheckoutStore? {
        guard let workspaceId = store.agent?.workspaceId,
            let descriptor = session.workspaceDirectory.workspace(id: workspaceId)
        else { return nil }
        return session.checkout(for: descriptor)
    }

    /// Builds the file index once, then filters locally.
    func loadMentionIndexIfNeeded() async {
        guard let checkout = mentionCheckout else { return }
        await mentionIndex.build(using: checkout.files)
        // A cancelled debounce does not stop the build it started (cancel only shows at the
        // awaits), so the newest query would otherwise match an empty or half-built index.
        // Wait the shared build out; a cancelled waiter leaves it to its successor.
        while mentionIndex.isBuilding {
            if Task.isCancelled { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        if let query = ChatMentions.query(in: store.draft) {
            mentionMatches = mentionIndex.matches(query: query, recent: recentMentions)
        }
    }

    /// The mention popover's debounce, driven by the composer's draft observer. A bare `@`
    /// (empty query) is a mention too: it opens on recents and shallow rows at once, which is
    /// what the index's empty-query ranking already returns.
    func handleMentionQuery(_ query: String?) {
        mentionDebounce?.cancel()
        guard let query else {
            mentionMatches = []
            return
        }
        let needsIndex = mentionIndex.rows.isEmpty
        mentionDebounce = Task { [weak self] in
            if needsIndex { await self?.loadMentionIndexIfNeeded() }
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled, let self else { return }
            self.mentionMatches = self.mentionIndex.matches(
                query: query, recent: self.recentMentions)
        }
    }

    func handleMentionPick(_ row: MentionIndexRow) {
        Haptics.selection()
        if row.isDirectory {
            // Drill in: keep the popover open, token becomes `@path/`.
            replaceMentionToken(with: row.path + "/")
        } else {
            // Quote every path (upstream `formatQuotedFileMentionPath`) and drop the `@`:
            // upstream's `applyFileMentionReplacement` replaces `@query` with the quoted path,
            // so the draft becomes `"README.md"`, not `@"README.md"`.
            replaceMentionToken(with: ChatMentions.quotedPath(row.path) + " ", keepingAt: false)
            recentMentions.removeAll { $0 == row.path }
            recentMentions.insert(row.path, at: 0)
            if recentMentions.count > 8 { recentMentions.removeLast() }
        }
    }

    /// Replaces the trailing `@token` with `replacement`. Drill-in keeps the `@` (`@dir/`) so
    /// the menu stays open and filters by path; a file pick drops it, matching upstream's
    /// `applyFileMentionReplacement` (the `@` is part of the replaced range).
    func replaceMentionToken(with replacement: String, keepingAt: Bool = true) {
        let text = store.draft
        guard let at = text.lastIndex(of: "@") else { return }
        let before = text[..<at]
        store.draft = String(before) + (keepingAt ? "@" : "") + replacement
    }

    // MARK: Attachments

    var trayItems: [ComposerAttachmentItem] {
        attachmentStore.items(for: store.agentId)
    }

    /// Hands the image to the tray: the pill appears at once in its `.decoding` phase while the
    /// decode/resize/encode pass runs off main (§6). A decode failure lands on the pill, retryable.
    func attachImageData(_ data: Data, fileName: String) {
        attachmentStore.addImage(
            data: data, fileName: fileName, to: store.agentId, store: store)
    }

    /// Attaches files picked in Files. Each pill appears at once in the `.decoding` phase (which
    /// also holds Send) and its bytes are read off the main actor
    /// (`ComposerAttachmentStore.addFile`): `Data(contentsOf:)` here froze the composer for the
    /// length of the read, which for an iCloud file is a download.
    func attachFileURLs(_ urls: [URL]) {
        for url in urls {
            attachmentStore.addFile(url: url, to: store.agentId, store: store)
        }
    }

    /// The add menu's "Paste image" (upstream en.ts:157; failure copy en.ts:184).
    func pasteImageFromClipboard() {
        guard let image = UIPasteboard.general.image,
            let data = image.jpegData(compressionQuality: 1.0)
        else {
            showToast("Couldn't paste that image.")
            return
        }
        attachImageData(data, fileName: "pasted-\(UUID().uuidString.prefix(8)).jpg")
    }

    func retryAttachment(_ itemId: UUID) {
        attachmentStore.retry(itemId, in: store.agentId, store: store)
    }

    func removeAttachment(_ itemId: UUID) {
        attachmentStore.remove(itemId, from: store.agentId, store: store)
    }

    // MARK: Markdown and images

    func handleMarkdown(_ action: MarkdownAction) {
        switch action {
        case .openLink(let url):
            // CH29: `[text](/command)` inserts the command instead of opening a URL. Upstream
            // `matchCommandLink` only treats a root-relative link with a loaded name as one.
            if let token = slashCommandToken(for: url) {
                insertSlashCommand(token)
            } else {
                openURLFromEnvironment?(url)
            }
        case .command(let token):
            insertSlashCommand(token)
        case .copyCode(let code):
            Clipboard.copy(code)
            Haptics.light()
            showToast("Code copied")
        case .image(let image):
            // `![alt](url)` inside a sentence renders as one link-styled run (a thumbnail
            // would reflow the line), so tapping it is the only way to see the picture.
            presentInlineImage(image)
        case .previewCode(let language, let content):
            // Preview is explicit and never automatic (G5 §2 C8): closed html/svg fences
            // open the artifact page instead of rendering inline.
            let kind = language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            switch kind {
            case "svg":
                artifactDocument = ArtifactDocument(kind: .svg(source: content), shareImage: nil)
            case "html":
                artifactDocument = ArtifactDocument(
                    kind: .html(source: content, fileName: nil), shareImage: nil)
            default:
                break
            }
        default:
            break
        }
    }

    /// Opens an inline prose image full screen through the same loader the cards use. A workspace
    /// path is read first (cached, off main); a remote one is the viewer's own job.
    func presentInlineImage(_ image: MarkdownImage) {
        switch ProseImageSource.classify(image.source) {
        case .remote:
            inlineImage = InlineProseImage(markdown: image, uiImage: nil)
        case .rejected:
            // UNC hosts, Win32 device namespaces and remote `file:` URIs are not readable files:
            // reject them before the daemon read (f4a6d7841c). The rejected shapes are pinned in
            // `RichLocalSourceTests`, so no `files.fetch` can be sent for them.
            showToast("Couldn't read that image.")
        case .local(let path):
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard let loaded = await self.loadImage(path: path) else {
                    self.showToast("Couldn't read that image.")
                    return
                }
                self.inlineImage = InlineProseImage(markdown: image, uiImage: loaded)
            }
        }
    }

    /// Set by `ChatScreen` from `@Environment(\.openURL)`.
    var openURLFromEnvironment: ((URL) -> Void)?

    /// Focuses the composer (caret at its end). Wired by `ChatInputWiring` from the composer's
    /// focus binding; nil until that view appears. CH29: a tapped prose command link inserts the
    /// token and focuses, as upstream's `ComposerEditingSession.insertCommand` does.
    var focusComposer: (() -> Void)?

    /// Reads an inline image through `WorkspaceFiles.fetch` (never `read`, which writes the Files
    /// page's visible state) and decodes it off main at display resolution. Cached by
    /// `(workspaceId, path, width bucket)`.
    func loadImage(path: String) async -> UIImage? {
        guard let agent = store.agent, let workspaceId = agent.workspaceId,
            let descriptor = session.workspaceDirectory.workspace(id: workspaceId)
        else { return nil }
        // Decode at the width of the window this conversation is in; a different width (a resize,
        // Split View) is a different cache entry, bucketed so a drag does not decode per frame.
        let width = contentWidth > 0 ? contentWidth : Self.fallbackScreenWidth
        let maxPixel = Double(width * displayScale)
        let key = "\(workspaceId)\u{0}\(path)\u{0}\(Int(maxPixel / 256))" as NSString
        if let cached = imageCache.object(forKey: key) { return cached }
        let checkout = session.checkout(for: descriptor)
        guard let file = try? await checkout.files.fetch(path, maxBytes: 8 * 1024 * 1024),
            file.kind == .image, file.encoding == .base64, let content = file.content,
            let data = Data(base64Encoded: content)
        else { return nil }
        let image = await Task.detached(priority: .userInitiated) {
            ComposerImageProcessor.thumbnail(data: data, maxPixelSize: maxPixel)
        }.value
        guard let image else { return nil }
        let pixels = image.size.width * image.scale * image.size.height * image.scale
        imageCache.setObject(image, forKey: key, cost: Int(max(pixels, 1) * 4))
        return image
    }

    /// The scale of the screen this conversation is on, injected by `ChatScreen` from
    /// `@Environment(\.displayScale)`.
    var displayScale: CGFloat = 2

    /// The width of the conversation's window in points, written by `ChatInputWiring` from the
    /// view's geometry. Ignored by observation: it is read only when an image decodes, and a
    /// resize must not re-evaluate anything.
    @ObservationIgnored var contentWidth: CGFloat = 0

    /// A phone's width in points, for the rare case where the view has not been measured yet
    /// (an image requested before the first layout pass, previews).
    private static let fallbackScreenWidth: CGFloat = 430

    // MARK: Outline and end-of-transcript requests

    /// The fallback outline, memoized on the timeline it was built from (W8): the transcript
    /// reads `outlineItems` on every body pass — including once per streamed token — and the
    /// fallback maps every turn. The same (epoch, rows version) answers the cached list; any
    /// row change rebuilds it once. Ignored by observation (like `mediaIndexStorage`): the
    /// memo is written while a body reads it, and must never notify on its own (M05).
    @ObservationIgnored private var outlineMemoKey: OutlineMemoKey?
    @ObservationIgnored private var outlineMemoItems: [ChatOutlineItem] = []

    /// What the outline depends on. A streamed token changes none of it: prompts only come and go
    /// with whole turns (a send, a page of history, a rewind) or with the daemon's index.
    private struct OutlineMemoKey: Equatable {
        var indexed: Bool
        var epoch: String
        var count: Int
        var firstId: String?
        var lastId: String?
        var lastPromptSeq: Int?
    }

    /// The chat outline: the daemon's prompt index when the host serves it (the whole
    /// conversation, loaded or not), otherwise the loaded turns. Never pages history in.
    var outlineItems: [ChatOutlineItem] {
        let outline = store.promptOutline
        let key: OutlineMemoKey
        if outline.isSupported, !outline.prompts.isEmpty {
            key = OutlineMemoKey(
                indexed: true, epoch: outline.epoch ?? "", count: outline.prompts.count,
                firstId: nil, lastId: nil, lastPromptSeq: outline.prompts.last?.seq)
        } else {
            let turns = store.turns
            key = OutlineMemoKey(
                indexed: false, epoch: store.timeline.epoch ?? "", count: turns.count,
                firstId: turns.first?.id, lastId: turns.last?.id,
                lastPromptSeq: turns.last?.userMessage?.seqStart)
        }
        if let outlineMemoKey, outlineMemoKey == key { return outlineMemoItems }
        let items: [ChatOutlineItem]
        if key.indexed {
            items = outline.prompts.map { ChatOutlineItem(seq: $0.seq, preview: $0.preview) }
        } else {
            items = store.turns.compactMap { turn in
                guard let row = turn.userMessage, case .userMessage(let message) = row.item else {
                    return nil
                }
                return ChatOutlineItem(
                    seq: row.seqStart, preview: PromptOutline.previewText(message.text))
            }
        }
        outlineMemoKey = key
        outlineMemoItems = items
        return items
    }

    /// "Jump to message…" is offered once the conversation has enough prompts for the rail.
    var outlineAvailable: Bool {
        outlineItems.count >= ChatOutlineRail.minimumPrompts
    }

    /// The newest prompt's sequence, without building the outline. The reading-position report
    /// runs during a scroll, so it must not map every turn into a list (R-1); this stops at the
    /// first (newest) turn that carries a user message.
    var lastPromptSeq: Int? {
        if store.promptOutline.isSupported, let last = store.promptOutline.prompts.last {
            return last.seq
        }
        for turn in store.turns.reversed() {
            guard let row = turn.userMessage, case .userMessage = row.item else { continue }
            return row.seqStart
        }
        return nil
    }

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

    func requestEndScroll() {
        endScrollRequest += 1
    }

    /// "Back to the end" (D1 §3): follow comes back at once and the transcript glides there, so
    /// the button leaves the screen on touch-down instead of fading out under the finger.
    func returnToEnd() {
        anchoringToAnswer = false
        isFollowing = true
        backToEnd.returnedToEnd()
        jumpToEndRequest += 1
    }

    func dismissKeyboard() {
        dismissKeyboardRequest += 1
    }

    // MARK: Environment

    /// The system's Reduce Motion, injected by `ChatScreen` (the controller has no environment).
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
