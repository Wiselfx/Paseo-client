#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit

/// The one composer (R6 §5): the conversation's two-row card, and the draft's card once it is
/// expanded. Every derived value (`canSend`, `slashQuery`, `mentionQuery`) is computed here, so
/// the rest of the screen never reads the draft. The one exception is the expand control's
/// visibility, which the field itself decides from its own layout (`ComposerUITextView`) because
/// only the text layout knows the draft's real line count (H3 §2).
///
/// **Reads:** the text binding, `store.isRunning`, `store.actionError`, `store.agent` (model,
/// provider, features), and the controller's slash / mention / queue / attachment / dictation /
/// voice state. The context meter reads `store.contextUsage` itself, one control wide
/// (`ComposerContextMeter`, H3 §1).
struct ComposerView: View {
    let mode: ComposerMode
    /// The conversation; nil in draft mode.
    let store: ConversationStore?
    /// The open agent's controller; nil in draft mode.
    let controller: ChatController?
    /// Draft mode: the session's stores (catalogue for create, the upload channel, agents).
    let draftHost: HostSession?
    /// Draft mode: the shell creates the agent and swaps its conversation in (D2 §3).
    let onSubmit: ((DraftSubmission) -> Void)?

    /// The composer's text, read and written through the store the mode names. Not a `Binding`
    /// handed in by the parent (W1): a binding whose getter reads the draft, created in the parent's body
    /// is evaluated by SwiftUI when it compares the view's inputs, which made `store.draft` a
    /// dependency of `ChatScreen.body` and re-ran the screen, the composer and the bars on every
    /// keystroke. Here the read happens in this view's own body only.
    private var text: String {
        get {
            switch mode {
            case .conversation: store?.draft ?? ""
            case .draft(let draft): draft.text
            }
        }
        nonmutating set {
            switch mode {
            case .conversation: store?.draft = newValue
            case .draft(let draft): draft.text = newValue
            }
        }
    }

    private var textBinding: Binding<String> {
        Binding(get: { text }, set: { text = $0 })
    }
    /// The composer's focus. A plain `Bool`, not `@FocusState`: nothing SwiftUI-focusable is
    /// bound to it (`ComposerTextView` is a `UITextView`), and SwiftUI drops writes to a
    /// `FocusState` with no view bound to it — which is what resigned the field on every
    /// keystroke (E1 §1).
    @Binding var focused: Bool

    /// Draft mode's own tray: there is no agent id to key the shared store by yet, and a draft
    /// uploads through the session's channel before the create request. Its loading, upload pump
    /// and stash for a failed create live in `DraftAttachmentTray`, not here.
    @State private var draftTray = DraftAttachmentTray()
    /// The draft's slash-command and mention menus. Built with the composer, so a draft's command
    /// list and file index live exactly as long as its screen (CP19).
    @State private var draftMenus = DraftMenus()
    /// The draft's own dictation, built on first use (W1): `State(initialValue:)` runs its argument on
    /// every parent pass, and a conversation never touches this one.
    @State private var draftDictationHolder = LazyDictation()
    private var draftDictation: DictationController { draftDictationHolder.controller }
    @State private var showDraftControls = false
    @State private var showDraftFullScreen = false
    /// A voice control chosen in the full-screen editor. The start waits for the cover's
    /// `onDismiss` so the dictation overlay or voice bar underneath is on screen first, matching
    /// upstream's `exitFullscreen()` before either start.
    @State private var fullScreenVoiceRequest: FullScreenVoiceRequest?

    private enum FullScreenVoiceRequest {
        case dictation
        case voice
    }
    /// A chord pressed while the full-screen editor covers the composer. The cover is
    /// dismissed first, then the chord runs from `onDismiss`, so the picker is never asked to
    /// present from under a cover that is still going away.
    private enum FullScreenChord {
        case model, effort, mode, dictation, voice
    }
    @State private var pendingFullScreenChord: FullScreenChord?

    @State private var photoSelection: [PhotosPickerItem] = []
    @State private var showCameraPicker = false
    @State private var showFileImporter = false
    @State private var showForgePicker = false
    @State private var viewedImage: ViewedAttachmentImage?
    /// A file or workspace row is hovering over the card. Drives the drop-target ring only; it
    /// never changes the card's layout.
    @State private var isDropTargeted = false
    /// Auto-attaches forge URLs typed into the field (CP14). Owned here so a manual removal and
    /// the host's lookup pass share one "removed" memory; the host view reads the text.
    @State private var forgeAutoAttach = ForgeAutoAttach()
    /// Whether the tall draft's expand control is in the card's corner, and with it whether the
    /// field reserves the corner's trailing column. **Written by the field** from its own laid-out
    /// line count, only when the answer flips: sticky between `ComposerMetrics.expandShowLines`
    /// and `expandHideLines` (H3 §2), so a word wrapping at the threshold cannot flicker the
    /// control and re-flow the text on consecutive keystrokes.
    @State private var expandVisible = false
    /// A send is waiting for the daemon dictation's final transcript (DV2). A second tap must
    /// not queue a second send behind the same finish.
    @State private var sendAfterDictationPending = false
    /// A draft's "why dictation cannot start" line (DV3). A conversation says the same in a
    /// toast; the draft has no toast, so it says it under the field like its other errors.
    @State private var dictationNotice: String?
    /// Up/Down recall of the messages already sent to this agent (CP21). A reference held in
    /// `@State` so the field's key handler and the menus' suppression share one recall position
    /// without the composer body depending on it: a key press already re-renders through the
    /// draft, which is what `isShowing` is read against.
    @State private var recall = ComposerRecall()
    /// The voice row outlives the lane by one gather (1.0–1.2 s): the stop action has already
    /// run, but the knot still has to travel home. Cleared by a timer; never animation state.
    @State private var lingeringVoice: VoiceModeSession?

    @Environment(\.composerFocusRequested) private var composerFocusRequested
    /// The panel's "Add to chat" bridge; it asks this composer for a workspace-file pill.
    @Environment(\.chatMentionAction) private var chatMentionAction
    /// Opens this window's workspace panel on Changes (the review pill), without touching another
    /// window showing the same workspace.
    @Environment(\.openWorkspaceChanges) private var openWorkspaceChanges
    @Environment(\.shellDrawer) private var shellDrawer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(DefaultSendBehavior.storageKey) private var defaultSend = DefaultSendBehavior.steer.rawValue
    /// The one-time tip about touch-and-hold queueing has been shown.
    @AppStorage(PaseoSettingsKeys.queueHintSeen) private var queueHintSeen = false
    /// Settings → General → Layout: the composer sits on the same reading column as the
    /// transcript. nil (Full) leaves the whole pane.
    @AppStorage(ClaudeContentWidth.storageKey) private var contentWidthRaw =
        ClaudeContentWidth.defaultRaw

    private var contentMaxWidth: CGFloat? {
        ClaudeContentWidth.maxWidth(contentWidthRaw)
    }

    /// How many lines the field grows to before it scrolls (`ComposerFieldLimit`). The screen
    /// measures the space it offers and passes the answer in: the composer's own height follows its
    /// content (and its menus), so it can't tell how much room the screen has.
    let fieldLineLimit: Int

    init(
        mode: ComposerMode, store: ConversationStore, controller: ChatController,
        focused: Binding<Bool>, fieldLineLimit: Int = ComposerFieldLimit.unmeasured
    ) {
        self.mode = mode
        self.store = store
        self.controller = controller
        self.draftHost = nil
        self.onSubmit = nil
        self._focused = focused
        self.fieldLineLimit = fieldLineLimit
    }

    /// The draft screen's composer: the same card, before its agent exists (R6 §5).
    init(
        draft: DraftSession, session: HostSession, onSubmit: @escaping (DraftSubmission) -> Void,
        focused: Binding<Bool>, fieldLineLimit: Int = ComposerFieldLimit.unmeasured
    ) {
        self.mode = .draft(draft)
        self.store = nil
        self.controller = nil
        self.draftHost = session
        self.onSubmit = onSubmit
        self._focused = focused
        self.fieldLineLimit = fieldLineLimit
    }

    var body: some View {
        let _ = PaseoPerf.body("Composer")
        let _ = PaseoPerf.why(Self.self)
        // Spacing 0: each piece above the card carries its own 6 pt, so an absent one leaves no gap.
        VStack(alignment: .leading, spacing: 0) {
            if !isDraft, let store, let controller {
                // The only part of the composer that reads the text on every keystroke.
                ComposerMenus(
                    store: store, controller: controller, recall: recall, focused: $focused)
                if controller.showsQueue {
                    ComposerQueueStack(
                        controller: controller, focused: $focused,
                        sendBehavior: defaultSendBehavior)
                        .transition(
                            reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
                }
            } else if isDraft, let draft = draftSession, let session = draftHost {
                // A draft lists the commands its picks would have, before the agent exists
                // (upstream #5594).
                DraftComposerMenus(
                    draft: draft, session: session, menus: draftMenus, focused: $focused)
            }
            composerCard
        }
        // "Back to the end" reads where the composer starts (card, menus and queue included).
        .anchorPreference(key: BackToEndAnchorKey.self, value: .bounds) {
            BackToEndAnchors(composer: $0)
        }
        .padding(.horizontal, isDraft && !composerExpanded ? Space.lg : ComposerMetrics.sideInset)
        // Cap the column to the Layout setting and centre it; on a phone the default cap is wider
        // than the pane, so this is a no-op until a narrower custom width is chosen.
        .frame(maxWidth: contentMaxWidth ?? .infinity, alignment: .leading)
        .frame(maxWidth: .infinity)
        // While the field is focused the keyboard is up, and the card keeps 8 pt above it, as
        // Claude's does (N3 C). Focus is the flag the field keeps in sync with the keyboard; no
        // keyboard arithmetic, and nothing changes while the keyboard is down.
        .padding(.bottom, focused ? Space.sm : 0)
        .animation(Motion.disclosure.resolved(reduceMotion: reduceMotion), value: focused)
        // The pill's wider margin is part of the same disclosure as its height and corner: the
        // card widens while it grows, so the field slides instead of jumping (E1 §4).
        .animation(
            Motion.disclosure.resolved(reduceMotion: reduceMotion), value: composerExpanded)
        .animation(Motion.feedback.resolved(reduceMotion: reduceMotion), value: queueIsVisible)
        .animation(Motion.feedback.resolved(reduceMotion: reduceMotion), value: fastModeActive)
        .onChange(of: photoSelection) { _, items in
            guard !items.isEmpty else { return }
            handlePickedPhotos(items)
        }
        .onChange(of: draftSession?.error) { _, error in
            // Creation failed in the shell: the draft stayed on screen, so the tray comes back.
            // Anything attached in the meantime wins over the stash.
            guard error != nil else { return }
            draftTray.restoreStash()
        }
        // The draft composer mirrors the workspace's review pill, as upstream's draft composer
        // subscribes to the same workspace attachment scope (an agent composer reads its own
        // per-agent copy instead).
        .task(id: draftReviewSync) { syncDraftReview() }
        .onAppear {
            installComposerKeyboard()
            installDraftEscape()
            guard isDraft else { return }
            draftDictation.host = draftHost
            draftDictation.onDraft = { text = $0 }
        }
        .onDisappear {
            if let owner = keyboardOwner {
                shellDrawer?.removeComposerActions(owner: owner)
                if isDraft { shellDrawer?.removeEscapeHandler(owner: owner) }
            }
            guard isDraft else { return }
            draftDictation.stop(keepingDraft: true)
        }
    }

    // MARK: Derived (all local to the composer)

    /// Whether the text is only whitespace. Read from the store's flag, which changes only when the
    /// answer flips: the chrome below never depends on the text itself, so a keystroke re-runs
    /// only `ComposerMenus` and the field.
    private var draftIsBlank: Bool {
        switch mode {
        case .conversation: store?.draftIsBlank ?? true
        case .draft(let draft): draft.textIsBlank
        }
    }

    /// One O(lines) pass per text change, and only while the draft is being typed into: what the
    /// expand control's visibility is decided from (H3 §2).
    private var isDraft: Bool {
        if case .draft = mode { return true }
        return false
    }

    /// Whether the corner expand control is on screen: the field's laid-out line count said the
    /// draft is tall (`ComposerTextView.expandVisible`, H3 §2) and the card is open — the at-rest
    /// pill is one line tall and its own mic owns that corner.
    private var expandControlShown: Bool { expandVisible && composerExpanded }

    private var draftSession: DraftSession? {
        if case .draft(let draft) = mode { return draft }
        return nil
    }

    /// §4.1: the draft's one-line pill at rest becomes the two-row card once focused, holding
    /// text, an attachment, an error or dictation. A live conversation is always the card (V5 §4.4).
    private var composerExpanded: Bool {
        guard isDraft else { return true }
        return focused || !draftIsBlank || !trayItems.isEmpty || errorText != nil
            || (activeDictation?.isListening ?? false)
            || (activeDictation?.isProcessing ?? false)
            || (activeDictation?.failure != nil)
    }

    /// The dictation controller that belongs to this composer: the conversation's or a draft's own.
    private var activeDictation: DictationController? {
        controller?.dictation ?? draftDictation
    }


    private var trayItems: [ComposerAttachmentItem] {
        controller?.trayItems ?? draftTray.items
    }

    /// The workspace review pill this draft mirrors; nil for a conversation (its pill lives in
    /// the per-agent store) and for a workspace with no published review.
    private var draftReviewSync: WorkspaceReviewPill? {
        guard isDraft, let workspaceId = draftSession?.workspaceId else { return nil }
        return WorkspaceReviewPillStore.shared.pill(forWorkspace: workspaceId)
    }

    private func syncDraftReview() {
        guard isDraft else { return }
        draftTray.syncReview(draftReviewSync)
    }

    private var hasUploadingAttachment: Bool {
        trayItems.contains { item in
            switch item.phase {
            case .decoding, .pending, .uploading: true
            case .done, .attached, .failed: false
            }
        }
    }

    private var readyAttachments: [AgentAttachment] {
        trayItems.compactMap { item -> AgentAttachment? in
            switch item.phase {
            case .done(let attachment): .uploadedFile(attachment)
            case .attached(let attachment): attachment
            case .decoding, .pending, .uploading, .failed: nil
            }
        }
    }

    /// Send is enabled with an empty draft when there's a finished attachment; disabled while an
    /// upload is in flight.
    private var canSend: Bool {
        guard !hasUploadingAttachment else { return false }
        if let draft = draftSession {
            return draft.canSend(hasAttachments: !readyAttachments.isEmpty)
        }
        if !draftIsBlank { return true }
        return !readyAttachments.isEmpty
    }

    /// What the card shows under the field when something went wrong.
    private var errorText: String? {
        if let store { return store.actionError }
        return draftTray.error ?? draftSession?.error ?? dictationNotice
    }

    /// Asked once: the answer cannot change while the app runs, and the call costs 1 to 2 ms, which
    /// the composer's body paid on every evaluation (W1).
    private static let cameraIsAvailable = UIImagePickerController.isSourceTypeAvailable(.camera)
    private var cameraAvailable: Bool { Self.cameraIsAvailable }

    private var composerFieldLineLimit: Int { fieldLineLimit }

    private var modelChipTitle: String {
        // A staged switch names its provider's model, and the chip keeps naming it until the
        // switch is sent or cleared (upstream's provider picker writes the staged draft).
        if let store,
            let staged = store.providerSwitch.effective(
                for: store.agentId, liveProvider: store.agent?.provider)
        {
            let catalog = controller?.session.agentControl
            if let model = staged.model {
                return catalog?.models(forProvider: staged.provider)
                    .first(where: { $0.id == model })?.label ?? model
            }
            return catalog?.defaultModel(forProvider: staged.provider)?.label
                ?? catalog?.provider(staged.provider)?.label
                ?? staged.provider
        }
        return modelLabel ?? "Model"
    }

    /// The staged switch's provider label, or nil when no different provider is staged (or the
    /// host does not support switching). Read by the banner above the field.
    private var stagedProviderLabel: String? {
        guard let store,
            let staged = store.providerSwitch.effective(
                for: store.agentId, liveProvider: store.agent?.provider)
        else { return nil }
        return controller?.session.agentControl.provider(staged.provider)?.label ?? staged.provider
    }

    private var modelLabel: String? {
        if let draft = draftSession {
            guard let catalog = draftHost?.agentControl, let modelId = draft.modelId else {
                return nil
            }
            return catalog.models(forProvider: draft.providerId ?? "")
                .first(where: { $0.id == modelId })?.label ?? modelId
        }
        guard let store, let agent = store.agent else { return nil }
        let catalog = controller?.session.agentControl
        if let id = agent.model,
            let match = catalog?.models(forProvider: agent.provider).first(where: { $0.id == id })
        {
            return match.label
        }
        return catalog?.defaultModel(forProvider: agent.provider)?.label ?? agent.model
    }

    private var thinkingLabel: String? {
        if let draft = draftSession, let thinkingId = draft.thinkingOptionId,
            let modelId = draft.modelId
        {
            return draftHost?.agentControl
                .thinkingOptions(forProvider: draft.providerId ?? "", modelId: modelId)
                .first(where: { $0.id == thinkingId })?.label
        }
        guard let store, let agent = store.agent,
            let resolvedId = agent.effectiveThinkingOptionId ?? agent.thinkingOptionId,
            let modelId = agent.model, let catalog = controller?.session.agentControl
        else { return nil }
        // The agent runs on its level even when the model's list leaves it out (upstream
        // 08298dcc10). Appending it makes the composer name it instead of showing nothing.
        let options = catalog.thinkingOptions(forProvider: agent.provider, modelId: modelId)
        return ThinkingOptionResolution.thinkingOptions(options, including: resolvedId)
            .first(where: { $0.id == resolvedId })?.label
    }

    /// The provider's fast-mode toggle, matched by the upstream id `"fast_mode"`
    /// (`packages/app/src/agent-controls/policy.ts:4`).
    private var fastModeFeature: AgentFeature.Toggle? {
        guard let features = store?.agent?.features else { return nil }
        for feature in features {
            if case .toggle(let toggle) = feature, toggle.id == "fast_mode" {
                return toggle
            }
        }
        return nil
    }

    private var fastModeActive: Bool { fastModeFeature?.value == true }

    /// The workspace's forge, from the checkout's PR status. Unknown reads as GitHub.
    private var forgeId: String {
        // Read-only: never create a checkout store from a view's body.
        guard let store, let workspaceId = store.agent?.workspaceId,
            let checkout = controller?.session.existingCheckout(workspaceId)
        else { return "github" }
        let forge = checkout.prStatus?.forge?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return forge.isEmpty ? "github" : forge
    }

    private var forgeIsGitLab: Bool { forgeId.lowercased() == "gitlab" }

    private var voice: VoiceModeSession? { controller?.session.voiceSession }
    private var voiceActiveForAgent: Bool {
        guard let controller, let store else { return false }
        return controller.session.voiceSession.isVoiceMode(for: store.agentId)
    }

    private var queueIsVisible: Bool { controller?.showsQueue == true }

    private var defaultSendBehavior: DefaultSendBehavior {
        DefaultSendBehavior(rawValue: defaultSend) ?? .steer
    }

    // MARK: Card

    private var composerCard: some View {
        VStack(alignment: .leading, spacing: composerExpanded ? ComposerMetrics.fieldRowGap : 0) {
            // DV8/DV9: the overlay also owns the row while a daemon stop waits for its final
            // transcript and while a recording has failed, so the field, Send and the mic stay
            // unreachable and Retry/Discard cannot rewrite a draft that has moved on.
            if let dictation = activeDictation,
                dictation.isListening || dictation.isProcessing || dictation.failure != nil
            {
                DictationOverlay(
                    dictation: dictation,
                    // SPEC §15: the dictation exit is spoken, never its start (the mic is live
                    // and speech would be transcribed).
                    onCancel: {
                        dictation.cancel()
                        AccessibilityNotification.Announcement("Dictation cancelled").post()
                    },
                    // DV2: daemon dictation has no transcript until the host answers the
                    // finish, so accept (and accept-and-send) wait for it. The on-device path
                    // returns immediately.
                    onAccept: {
                        AccessibilityNotification.Announcement("Inserted").post()
                        Task { @MainActor in await dictation.finish(keepingDraft: true) }
                    },
                    // Route through `send()` rather than finishing here: `send()` owns the
                    // `sendAfterDictationPending` guard and the daemon/on-device split, so a
                    // concurrent tap on Send cannot resume on the same finish and send twice.
                    // A failed dictation is abandoned there before the draft is read, so Retry
                    // and Discard can no longer rewrite what is sent.
                    onAcceptAndSend: {
                        AccessibilityNotification.Announcement("Sent").post()
                        send()
                    },
                    onRetry: retryDictation,
                    onDiscard: { dictation.discardFailure() })
            } else {
                if composerExpanded, !trayItems.isEmpty {
                    ComposerAttachmentTray(
                        items: trayItems,
                        uploads: store?.uploads ?? draftHost?.fileUploader,
                        onRemove: removeAttachment,
                        onRetry: retryAttachment,
                        onTapImage: { image in viewedImage = ViewedAttachmentImage(image: image) },
                        onOpenReview: openReview)
                }
                if composerExpanded, activeDictation?.isDenied == true {
                    ComposerDictationDeniedBanner()
                }
                if composerExpanded, let error = errorText {
                    Text(error)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.failureInk)
                        .padding(.horizontal, 8)
                        .transition(.opacity)
                }
                if composerExpanded, let stagedProviderLabel {
                    ProviderSwitchStaging(
                        providerLabel: stagedProviderLabel,
                        isRunning: store?.isRunning == true,
                        onCancel: {
                            if let store { store.providerSwitch.clear(for: store.agentId) }
                        })
                        .padding(.horizontal, 8)
                }
                fieldRow
                if composerExpanded,
                    voiceActiveForAgent || voice?.phase == .starting || lingeringVoice != nil
                {
                    voiceBar
                }
                if composerExpanded { composerControlRow }
            }
        }
        // One card for the live conversation and the draft. It never renders read-only or
        // disabled, so the focus binding is the whole rule: focused shows the neutral step.
        .composerCardChrome(expanded: composerExpanded, focused: focused)
        // The drop target answers the finger (or the drag) now: a single ring, no layout change.
        .overlay {
            RoundedRectangle(cornerRadius: composerExpanded ? Radius.composer : Radius.composerPill)
                .stroke(Palette.accentInk, lineWidth: ComposerMetrics.hairline)
                .opacity(isDropTargeted ? 1 : 0)
                .allowsHitTesting(false)
        }
        .animation(Motion.feedback.resolved(reduceMotion: reduceMotion), value: isDropTargeted)
        // Attachments arrive and leave in place: the card settles rather than cutting to the new
        // height. A count change is cheap; the tray's own pills carry their transitions.
        .animation(Motion.settle.resolved(reduceMotion: reduceMotion), value: trayItems.count)
        .animation(Motion.settle.resolved(reduceMotion: reduceMotion), value: errorText)
        // A pill landed: the soft confirmation the design system reserves for "attachment added".
        .paseoFeedback(.light, trigger: trayItems.count) { old, new in new > old }
        // Zero-size: it only observes the text, remote and tray and drives the auto-attach pass.
        .background(alignment: .topLeading) {
            ForgeAutoAttachHost(
                autoAttach: forgeAutoAttach,
                mode: mode,
                store: store,
                controller: controller,
                draftHost: draftHost,
                draftTray: draftTray,
                onAdd: addForgeAttachment)
        }
        .animation(Motion.disclosure.resolved(reduceMotion: reduceMotion), value: composerExpanded)
        .onChange(of: voiceActiveForAgent) { _, active in
            voiceVisibilityChanged(active)
        }
        .onChange(of: composerFocusRequested.wrappedValue) { _, requested in
            guard requested else { return }
            focused = true
            composerFocusRequested.wrappedValue = false
        }
        // A request set before this composer mounted (the new-agent deep link
        // creates its draft first): consume it on appear, or it would never fire.
        .onAppear {
            guard composerFocusRequested.wrappedValue else { return }
            focused = true
            composerFocusRequested.wrappedValue = false
        }
        .onChange(of: controller?.dismissKeyboardRequest) { _, _ in
            focused = false
        }
        // The crab stands on the card's top edge, flush with its trailing edge.
        .overlay(alignment: .topTrailing) { mascotCrab }
        .sheet(isPresented: $showDraftControls) {
            if let draft = draftSession, let session = draftHost {
                DraftControlsSheet(session: session, draft: draft)
            }
        }
        .fullScreenCover(
            isPresented: fullScreenComposerBinding,
            onDismiss: {
                startRequestedFullScreenVoice()
                runPendingFullScreenChord()
            }
        ) {
            FullScreenComposer(
                draft: textBinding,
                isRunning: store?.isRunning ?? false,
                // The same rule the inline primary uses: no upload in flight, and something to
                // send (text or a finished attachment). An attachments-only message sends here.
                canSend: canSend,
                placeholder: placeholder,
                voiceControls: fullScreenVoiceControls,
                onToggleModel: { exitFullScreen(.model) },
                onCycleEffort: { exitFullScreen(.effort) },
                onCycleMode: { exitFullScreen(.mode) },
                onToggleDictation: { exitFullScreen(.dictation) },
                onToggleVoice: { exitFullScreen(.voice) }
            ) { send() }
        }
        .modifier(ComposerSheets(
            controller: controller,
            store: store,
            showFileImporter: $showFileImporter,
            showForgePicker: $showForgePicker,
            showCameraPicker: $showCameraPicker,
            viewedImage: $viewedImage,
            forgeIsGitLab: forgeIsGitLab,
            onFileURLs: attachFileURLs,
            onFileImportError: reportAttachmentError,
            onCameraImage: attachCameraImage,
            onForgePick: { item in
                toggleForgeAttachment(item)
                showForgePicker = false
            }))
        .modifier(ComposerVoiceWiring(controller: controller))
        // CP15/CP10: a workspace file row dragged from Files attaches a workspace-file pill; a
        // file or image dropped from another app attaches its bytes (upstream
        // `composer/attachments/drop.ts`). Refused while an upload is in flight, the same window
        // upstream disables drops in.
        .dropDestination(for: ComposerDropItem.self) { items, _ in
            guard !items.isEmpty, !hasUploadingAttachment else { return false }
            handleDrop(items)
            return true
        } isTargeted: { targeted in
            isDropTargeted = targeted
        }
        // "Add to chat" from the panel: attach the workspace file here, close the panel and put
        // the caret back in the field. Also consumed on appear, for a request that landed before
        // this composer mounted.
        .onChange(of: chatMentionAction?.requestedWorkspaceFile) { _, _ in
            consumeWorkspaceFileRequest()
        }
        .onAppear(perform: consumeWorkspaceFileRequest)
    }

    private var fullScreenComposerBinding: Binding<Bool> {
        Binding(
            get: { controller?.showFullScreenComposer ?? showDraftFullScreen },
            set: { value in
                if controller != nil {
                    controller?.showFullScreenComposer = value
                } else {
                    showDraftFullScreen = value
                }
            })
    }

    /// CP41 (absorbs DV14): the full-screen editor gets the same dictation and voice entries the
    /// inline card has, and reports a start back here. Conditions mirror `dictateButton` and
    /// `primaryState`: no mic while voice owns the lane (or is starting), and the voice entry only
    /// where the inline primary would be `.voice` — the host offers it, nothing is typed or
    /// attached, and no turn is running.
    private var fullScreenVoiceControls: FullScreenComposer.VoiceControls {
        let dictation = activeDictation
        let voiceStarting = voice?.phase == .starting
        let voiceLive = voiceActiveForAgent
        return FullScreenComposer.VoiceControls(
            showsMic: !voiceLive && !voiceStarting && dictation != nil,
            isDictating: dictation?.isListening == true,
            onStopDictation: { dictation?.stop(keepingDraft: true) },
            onRequestDictation: { fullScreenVoiceRequest = .dictation },
            showsVoiceEntry:
                !isDraft && !voiceLive && !voiceStarting && store?.isRunning != true
                && !hasUploadingAttachment && draftIsBlank && readyAttachments.isEmpty
                && voiceCanStart && voice?.isVoiceSwitching != true
                && dictation?.isListening != true,
            onRequestVoice: { fullScreenVoiceRequest = .voice })
    }

    /// Runs the control chosen in the full-screen editor once the cover is gone. Both entries
    /// leave full screen before starting, as upstream does, so their controls are visible.
    private func startRequestedFullScreenVoice() {
        guard let request = fullScreenVoiceRequest else { return }
        fullScreenVoiceRequest = nil
        switch request {
        case .dictation: activeDictation?.toggle(currentDraft: text)
        case .voice: toggleVoiceMode()
        }
    }

    /// The draft overlays its add button on the field's leading edge at rest, so the field keeps
    /// one structural position and the keyboard holds when the pill grows (§4.1).
    ///
    /// The expand control hangs off this row's trailing corner: measuring from the field is what
    /// keeps it exactly over the text it takes room from, whatever sits above (H3 §2).
    private var fieldRow: some View {
        Group {
            if isDraft {
                HStack(spacing: ComposerMetrics.controlFrameSpacing) {
                    composerTextField
                        // The collapsed pill overlays the add control on the field's leading edge;
                        // the extra `controlOverhang` keeps the glyph where it is once the row
                        // hangs its 44 pt frame into the card's padding, so the add and mic discs
                        // sit the same 8 pt from the card as they do in the expanded control row.
                        .padding(
                            .leading,
                            composerExpanded
                                ? 0 : ComposerMetrics.hitSize + ComposerMetrics.controlOverhang)
                        .overlay(alignment: .leading) {
                            if !composerExpanded { composerAddMenu }
                        }
                    if !composerExpanded { dictateButton }
                }
                .padding(.horizontal, composerExpanded ? 0 : -ComposerMetrics.controlOverhang)
            } else {
                composerTextField
            }
        }
        .overlay(alignment: .topTrailing) {
            ComposerExpandButton(isShown: expandControlShown, action: expandComposer)
                // Up into the card's padding, the same 8 pt the card's own padding is, so the
                // control sits in the card's corner — not 8 pt below it (E1 §4).
                .padding(.top, -ComposerMetrics.verticalInset)
                // Opacity only: the card keeps its height and the field keeps its width, so the
                // control fades in over the reserve the field already carries.
                .animation(
                    Motion.fade.resolved(reduceMotion: reduceMotion), value: expandControlShown)
        }
    }

    private var composerTextField: some View {
        // D2 §2: a `UITextView` under SwiftUI, so a pasted image has somewhere to land. The face,
        // the ink tint, the placeholder, the grow-to-cap height and the focus binding are all
        // applied there; ⌘↩ still belongs to the send button.
        ComposerTextView(
            text: textBinding,
            isFocused: $focused,
            placeholder: placeholder,
            lineLimit: composerFieldLineLimit,
            isPill: isDraft && !composerExpanded,
            // The field decides this from its own layout and writes it only when it flips, so no
            // keystroke scans the draft to guess a line count (H3 §2).
            expandVisible: $expandVisible,
            // The field gives the control its column back while the control is on screen: written
            // only when the control appears or disappears, never per keystroke.
            reservesCornerControl: expandControlShown,
            onToggleModel: { toggleModelPicker() },
            onCycleEffort: { cycleEffort() },
            onCycleMode: { cycleMode() },
            onRecallKeyPress: { press in
                guard let store else { return nil }
                return recall.handleKeyPress(press) {
                    ComposerRecall.sentMessages(in: store.timeline.rows)
                }
            },
            // Hardware Return on every iOS device (upstream 5140065373). The field only registers
            // the command when it can send; `tapSend()` is the primary button's path, so a running
            // turn still honours DefaultSendBehavior (steer, queue or interrupt).
            canSubmit: canSend,
            onHardwareSubmit: { tapSend() }
        ) { images in
            attachPastedImages(images)
        }
        .accessibilityIdentifier("composer.draft")
    }

    /// One string in both modes, from upstream `composer.placeholders.mobile` (en.ts:117).
    private var placeholder: String {
        controller?.composerPrompt ?? "Message, @files, /commands"
    }

    /// The overlay's retry: a daemon failure replays its buffered audio; anything else starts a
    /// new recording.
    private func retryDictation() {
        activeDictation?.retryAfterFailure(currentDraft: text)
    }

    // MARK: Row 2

    private var composerControlRow: some View {
        HStack(alignment: .center, spacing: ComposerMetrics.controlFrameSpacing) {
            composerAddMenu
            // Each chip carries the same `controlOverhang` inset the discs do (inside
            // `composerChip`), so its capsule edge and a disc's edge keep one gap rhythm. The row
            // itself is laid out at the frame spacing, so the 44 pt targets touch exactly.
            composerModelChip
                // Keep the chip's own priority, so it still wins its space before the fixed-size
                // controls take theirs.
                .layoutPriority(1)
            fastModeChip
            Spacer(minLength: 0)
            contextMeter
            dictateButton
            composerPrimary
        }
        // The 44 pt hit frames hang into the card's padding, so the 36 pt circles sit 8 pt from
        // the card's edge, concentric with its corner (E1 §4).
        .padding(.horizontal, -ComposerMetrics.controlOverhang)
        .padding(.bottom, -ComposerMetrics.controlOverhang)
        // No animation on the meter: it never appears or disappears, and the reading changes
        // inside `ComposerContextMeter`, not here (H3 §1).
    }

    private var composerAddMenu: some View {
        ComposerAddMenu(
            photoSelection: $photoSelection,
            showCameraPicker: $showCameraPicker,
            showFileImporter: $showFileImporter,
            cameraAvailable: cameraAvailable,
            forgeIsGitLab: forgeIsGitLab,
            onPasteImage: pasteImageFromClipboard,
            onAddForge: openForgePicker,
            onMentionFile: mentionFile,
            onNewAgent: { controller?.newAgent(draft: text) },
            onCopyAgentId: { controller?.copyAgentId() })
    }

    private var composerModelChip: some View {
        ComposerModelChip(
            modelLabel: modelChipTitle,
            thinkingLabel: thinkingLabel,
            providerLabel: draftSession?.providerId == nil ? nil : draftProviderLabel,
            providerIconSvg: draftSession?.providerId == nil ? nil : draftProviderIconSvg
        ) {
            focused = false
            if controller != nil {
                controller?.sheet = .controls
            } else {
                showDraftControls = true
            }
        }
    }

    /// Draft only: the provider's label and brand mark in the model chip (§3.1).
    private var draftProviderLabel: String? {
        guard let providerId = draftSession?.providerId, let catalog = draftHost?.agentControl
        else { return nil }
        return catalog.provider(providerId)?.label ?? providerId
    }

    private var draftProviderIconSvg: String? {
        guard let providerId = draftSession?.providerId, let catalog = draftHost?.agentControl
        else { return nil }
        return catalog.provider(providerId)?.iconSvg
    }

    @ViewBuilder private var fastModeChip: some View {
        if fastModeActive {
            ComposerFastModeChip {
                Task { await store?.setFeatureToggle(featureId: "fast_mode", value: false) }
            }
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.9)))
        }
    }

    /// The meter's slot in the control row (H3 §1). In a conversation it is **always** occupied:
    /// the ring is there before the provider reports a window and stays at any percentage, so the
    /// row cannot reflow when usage arrives or when 70 % is crossed. The ring, its number and the
    /// empty track live in `ComposerContextMeter`, which is also the only view that reads the
    /// usage (R-1): this body never reads it, and the ring redraws only when the integer percent
    /// changes.
    ///
    /// The draft has no agent and will never have a window, so it has no slot: an empty 44 pt
    /// column would only take width from the model chip for the whole of the draft's life. Nothing
    /// moves at the hand-off either — the shell swaps the draft screen for the conversation, so the
    /// two rows are never on screen together.
    @ViewBuilder private var contextMeter: some View {
        if let store, !isDraft {
            ComposerContextMeter(store: store) {
                controller?.showContextSheet = true
            }
        }
    }

    /// Nothing while voice mode owns the mic (E1 §3): a second owner would take the shared
    /// `.playAndRecord` session and its teardown would deactivate voice mode's session.
    @ViewBuilder private var dictateButton: some View {
        // Also hidden while the lane is starting: `isVoiceMode` only becomes true once the daemon
        // accepts, and dictation must never own the mic inside that window — it would take the
        // shared session out from under the capture that is about to start.
        if !voiceActiveForAgent, voice?.phase != .starting, let dictation = activeDictation {
            // DV3: the host gates the mic. Offline or dictation off disables it; a reported
            // reason keeps it live so a tap says why instead of recording.
            let host = controller?.session ?? draftHost
            ComposerMicButton(
                isListening: dictation.isListening,
                // A live recording can always be stopped, even if the host drops meanwhile.
                isEnabled: dictation.isListening || (host?.isDictationControlEnabled ?? true)
            ) {
                if dictation.isListening {
                    dictation.stop(keepingDraft: true)
                } else if let reason = host?.dictationUnavailableReason {
                    reportDictationUnavailable(reason)
                } else {
                    dictationNotice = nil
                    dictation.toggle(currentDraft: text)
                }
            }
        }
    }

    @ViewBuilder private var voiceBar: some View {
        if let voice, let controller,
            voice.isVoiceMode || voice.phase == .starting || lingeringVoice === voice
        {
            VoiceBar(
                voice: voice,
                engine: controller.voiceEngine,
                isExiting: !voice.isVoiceMode && voice.phase != .starting)
        }
    }

    /// Keeps the stopped row on screen for the gather, then drops it. The lane is already gone;
    /// this is the only reason the visual outlives it.
    private func voiceVisibilityChanged(_ active: Bool) {
        guard let voice else { return }
        if active {
            lingeringVoice = nil
            return
        }
        guard voice.composerKnot.exitAt != nil else { return }
        lingeringVoice = voice
        let remaining = voice.composerKnot.exitRemaining()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(remaining + 0.05))
            if lingeringVoice === voice { lingeringVoice = nil }
        }
    }

    // MARK: The primary

    /// Voice mode first (it owns the lane), then anything to send, then a running turn, then the
    /// idle states. A truncated draft still sends: only `canSend` decides that it can.
    private var primaryState: ComposerPrimaryState {
        if voiceActiveForAgent { return .voiceActive }
        // An upload in flight has nothing to send yet; the table's disabled look says so without
        // inventing a second one.
        if hasUploadingAttachment { return .unavailable }
        if !draftIsBlank || !readyAttachments.isEmpty { return .send }
        if store?.isRunning == true { return .stop }
        if voiceCanStart { return .voice }
        return .unavailable
    }

    /// The host advertises realtime voice — even when it cannot run it this second (a missing
    /// model, a provider setting). The control stays live so a tap says why (E1 §3.5), instead
    /// of a disabled circle that swallows the tap and explains nothing.
    private var voiceCanStart: Bool {
        guard let voice else { return false }
        return voice.isVoiceAvailable || !voice.unavailableReason.isEmpty
    }

    private var primaryIsEnabled: Bool {
        switch primaryState {
        case .unavailable: return false
        case .send: return canSend
        case .voice, .voiceActive: return voice?.isVoiceSwitching != true
        case .stop: return true
        }
    }

    private var composerPrimary: some View {
        // No alternate action while idle, so a long press falls back to the normal tap (upstream
        // `resolveAlternateSendAction` returns nil with no turn running). The hint that names the
        // long press is keyed off this, so an idle button never promises queueing.
        let onQueue: (() -> Void)?
        if controller != nil, store?.isRunning == true {
            onQueue = { longPressSend() }
        } else {
            onQueue = nil
        }
        return ComposerPrimaryButton(
            state: primaryState,
            isEnabled: primaryIsEnabled,
            isMuted: voice?.isMuted ?? false,
            reduceMotion: reduceMotion,
            onTap: primaryTap,
            onQueue: onQueue)
    }

    private func primaryTap() {
        switch primaryState {
        case .voice, .voiceActive:
            toggleVoiceMode()
        case .stop:
            Task { await store?.cancel() }
        case .send, .unavailable:
            tapSend()
        }
    }

    // MARK: Sending

    private func tapSend() {
        if defaultSendBehavior == .queue, store?.isRunning == true {
            queueDraft()
            return
        }
        let running = store?.isRunning == true
        let behavior: String? = running && defaultSendBehavior == .interrupt ? "interrupt" : nil
        send(behavior: behavior)
        if running { teachQueueGesture() }
    }

    /// Queueing is a touch-and-hold on Send, which nothing on screen names. The first time a
    /// message goes out while a turn runs, a toast says so once; the tap itself is unchanged.
    private func teachQueueGesture() {
        guard !queueHintSeen, let controller else { return }
        queueHintSeen = true
        controller.showToast("Tip: touch and hold Send to queue a message instead")
    }

    /// Long-press on the send button: the opposite of the default between steer and queue
    /// (interrupt has no opposite there, so it queues).
    private func longPressSend() {
        // Idle has no alternate action: the press falls back to the default send rather than
        // queueing a message nothing would ever drain.
        guard store?.isRunning == true else {
            send()
            return
        }
        switch defaultSendBehavior {
        case .steer, .interrupt: queueDraft()
        case .queue: send()
        }
    }

    private func send(behavior: String? = nil) {
        focused = false
        // DV9: a live recording owns the composer, so this is reached with a failure only from
        // a programmatic send. Drop the failed recording without touching the draft first, so
        // its Retry/Discard can no longer rewrite what is about to be sent.
        if let dictation = activeDictation, dictation.failure != nil {
            dictation.abandonFailure()
        }
        // DV2: a daemon dictation has not produced its final transcript yet. Send only after
        // it arrives, so the bubble carries the daemon's text rather than the live partial.
        if let dictation = activeDictation, dictation.waitsForDaemonFinalBeforeSend {
            guard !sendAfterDictationPending else { return }
            sendAfterDictationPending = true
            Task { @MainActor in
                await dictation.finish(keepingDraft: true)
                sendAfterDictationPending = false
                // A finish that failed (stream error, timeout) reports through the overlay and
                // leaves the mirrored partial in the draft; sending it would ship text the host
                // never transcribed. Upstream only auto-sends from a successful transcript.
                guard dictation.failure == nil, !dictation.isProcessing else { return }
                sendNow(behavior: behavior)
            }
            return
        }
        sendNow(behavior: behavior)
    }

    private func sendNow(behavior: String? = nil) {
        // Both branches share the draft's guard: an upload in flight, or an empty draft with
        // nothing attached, means there is nothing to send from the inline primary, the
        // full-screen Send, Cmd-D or a dictation accept-and-send.
        guard canSend else { return }
        if let draft = draftSession {
            draftDictation.stop(keepingDraft: true)
            draftTray.error = nil
            draft.clearError()
            Haptics.send()
            // The tray leaves the field before the hop, with a copy kept for a failed create:
            // once the shell swaps the conversation in, this view's state is never written again
            // (D2 §3). The shell runs the create from a task it owns.
            let submission = DraftSubmission(
                text: draft.text, attachments: readyAttachments,
                reviewDraftKeys: draftTray.reviewDraftKeys)
            draftTray.stashForSubmission()
            onSubmit?(submission)
            return
        }
        controller?.dictation.stop(keepingDraft: true)
        controller?.send(behavior: behavior, attachments: readyAttachments)
    }

    private func queueDraft() {
        controller?.queueDraft(attachments: trayItems)
        guard controller?.isQueueNonEmpty == true else { return }
        text = ""
    }

    // MARK: Attachments

    private func attachFileURLs(_ urls: [URL]) {
        if let controller {
            controller.attachFileURLs(urls)
            return
        }
        guard let session = draftHost else { return }
        draftTray.addFiles(urls, session: session)
    }

    private func handlePickedPhotos(_ selection: [PhotosPickerItem]) {
        Task {
            var failed = 0
            for picked in selection {
                guard let data = try? await picked.loadTransferable(type: Data.self) else {
                    failed += 1
                    continue
                }
                attachImage(data, fileName: "photo-\(UUID().uuidString.prefix(8)).jpg")
            }
            photoSelection = []
            // A photo that would not load (an iCloud photo offline, an unsupported asset) is said
            // so, as the file and paste paths say theirs.
            guard failed > 0 else { return }
            reportAttachmentError(
                failed == 1 ? "Couldn't load that photo." : "Couldn't load \(failed) photos.")
        }
    }

    /// A camera frame: encoded off the main actor (a full-resolution frame is tens to hundreds of
    /// milliseconds of JPEG work), then through the same path as a picked photo.
    private func attachCameraImage(_ image: UIImage) {
        Task {
            guard let data = await ComposerImageProcessor.jpegData(of: image) else {
                reportAttachmentError("Couldn't read that photo.")
                return
            }
            attachImage(data, fileName: "photo-\(UUID().uuidString.prefix(8)).jpg")
        }
    }

    /// A failed pick, said where this mode says its errors: a toast in a conversation, the line
    /// under the field in a draft.
    private func reportAttachmentError(_ message: String) {
        if let controller {
            controller.showToast(message)
        } else {
            draftTray.error = message
        }
    }

    /// The daemon's reason for dictation being unavailable (DV3), said where this mode says its
    /// errors: a toast in a conversation, the line under the field in a draft.
    private func reportDictationUnavailable(_ reason: String) {
        if let controller {
            controller.showToast(reason)
        } else {
            dictationNotice = reason
        }
    }

    /// A picked or pasted image: the conversation hands it to its controller (which decodes off
    /// main into the shared tray); a draft shows the `.decoding` tile and does the same in its
    /// own tray.
    private func attachImage(_ data: Data, fileName: String) {
        if let controller {
            controller.attachImageData(data, fileName: fileName)
            return
        }
        guard let session = draftHost else { return }
        draftTray.addImage(data, fileName: fileName, session: session)
    }

    private func removeAttachment(_ id: UUID) {
        // Remember the ref: the URL is still in the text, and auto-attach must not put the pill
        // back after the user removed it (upstream `markForgeAttachmentRemoved`).
        if let item = trayItems.first(where: { $0.id == id }) {
            forgeAutoAttach.markRemoved(item)
        }
        if let controller {
            controller.removeAttachment(id)
            return
        }
        draftTray.remove(id)
    }

    /// Adds a forge pill the auto-attach pass resolved, through the same tray the picker uses.
    private func addForgeAttachment(_ attachment: AgentAttachment) {
        if let controller, let store {
            controller.attachmentStore.addForge(attachment, to: store.agentId, store: store)
        } else {
            draftTray.addForge(attachment)
        }
    }

    private func retryAttachment(_ id: UUID) {
        if let controller {
            controller.retryAttachment(id)
            return
        }
        guard let session = draftHost else { return }
        draftTray.retry(id, session: session)
    }

    /// The review pill's tap opens the workspace Changes page, where the comments are edited
    /// (upstream's `composer.attachments.openReview`). The page remembers the comparison it was
    /// last shown with, so a review made in "vs base" reopens on that diff. Works from a draft too:
    /// the shell's scene-local request opens Changes in this window's panel, and another window
    /// showing the same workspace keeps its own tab.
    private func openReview() {
        openWorkspaceChanges?()
    }

    private func pasteImageFromClipboard() {
        // Every image on the pasteboard, not just the first (D2 §2).
        Task { attachPastedImages(await PasteImageLoader.loadAll()) }
    }

    /// Pasted images, in pasteboard order, through the same path a picked photo takes.
    private func attachPastedImages(_ images: [Data]) {
        guard !images.isEmpty else {
            reportAttachmentError("Couldn't paste that image.")
            return
        }
        for data in images {
            attachImage(data, fileName: "pasted-\(UUID().uuidString.prefix(8)).jpg")
        }
    }

    private func mentionFile() {
        if text.isEmpty {
            text = "@"
        } else if text.hasSuffix(" ") || text.hasSuffix("\n") {
            text += "@"
        } else {
            text += " @"
        }
        focused = true
    }

    // MARK: Workspace files and drops

    /// "Add to chat" or a file-tree drag: a pill, not an `@path` text mention. Upstream attaches
    /// the file to the focused chat's draft (`use-add-file-to-chat.ts`).
    private func attachWorkspaceFile(_ path: String) {
        let file = WorkspaceFileAttachment(path: path)
        guard !file.path.isEmpty else { return }
        if let controller, let store {
            controller.attachmentStore.addWorkspaceFile(file, to: store.agentId)
        } else {
            draftTray.addWorkspaceFile(file)
        }
    }

    /// The panel's "Add to chat" request, consumed once. The shell's drawer closes and the field
    /// takes focus, as the text mention does.
    private func consumeWorkspaceFileRequest() {
        guard let request = chatMentionAction?.requestedWorkspaceFile else { return }
        chatMentionAction?.requestedWorkspaceFile = nil
        attachWorkspaceFile(request.path)
        focused = true
        shellDrawer?.close()
        Haptics.selection()
    }

    /// An external drop, in order: a dragged file URL becomes an image attachment (raster) or a
    /// file upload; a dragged workspace path becomes a workspace-file pill.
    private func handleDrop(_ items: [ComposerDropItem]) {
        var files: [URL] = []
        for item in items {
            switch item.content {
            case .path(let path): attachWorkspaceFile(path)
            case .file(let url):
                if isRasterImage(url) {
                    attachDroppedImage(url)
                } else {
                    files.append(url)
                }
            case .imageData(let data):
                attachImage(data, fileName: "dropped-\(UUID().uuidString.prefix(8)).jpg")
            }
        }
        if !files.isEmpty { attachFileURLs(files) }
        focused = true
    }

    /// Raster images are left to image handling, as upstream's `droppedItemsToSelectedFiles` does
    /// (`isRasterImagePath`); everything else goes through the file upload path.
    ///
    /// The set mirrors upstream's `RASTER_IMAGE_MIME_TYPE_BY_EXTENSION` exactly, rather than
    /// `UTType.conforms(to: .image)`: SVG, ICO and DNG conform to `.image` but are files upstream
    /// (commit 2c27f21a9, "Treat SVG attachments as files"). Routing one of those down the image
    /// path fails, because `ComposerImageProcessor` cannot decode it.
    private static let rasterImageExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "bmp", "heic", "heif", "avif", "tif", "tiff",
    ]

    private func isRasterImage(_ url: URL) -> Bool {
        Self.rasterImageExtensions.contains(url.pathExtension.lowercased())
    }

    /// A dropped image file: read it off main (a dropped URL may need its security scope), then
    /// the usual decode/downscale/upload path. A URL dropped from another app is scoped only for
    /// the read.
    private func attachDroppedImage(_ url: URL) {
        Task {
            let data = await Task.detached(priority: .userInitiated) { () -> Data? in
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                return try? Data(contentsOf: url)
            }.value
            guard let data else {
                reportAttachmentError("Couldn't read \(url.lastPathComponent).")
                return
            }
            // The bytes are re-encoded to JPEG, so the name must not keep the source extension
            // (a `photo.heic` pill would ride a JPEG body). Keep the user's base name, like
            // upstream's `fileName: file.name`, and swap the extension.
            let base = url.deletingPathExtension().lastPathComponent
            attachImage(
                data,
                fileName: base.isEmpty ? "dropped-\(UUID().uuidString.prefix(8)).jpg" : "\(base).jpg")
        }
    }

    private func openForgePicker() {
        guard let store, let controller else { return }
        if let workspaceId = store.agent?.workspaceId,
            let workspace = controller.session.workspaceDirectory.workspace(id: workspaceId)
        {
            let checkout = controller.session.checkout(for: workspace)
            Task { await checkout.loadPrStatus() }
        }
        showForgePicker = true
    }

    /// Toggles one picker row into the tray: picking an attached row removes it.
    private func toggleForgeAttachment(_ item: ForgeSearchItem) {
        guard let store, let controller else { return }
        if let existing = trayItems.first(where: { candidate in
            guard case .attached(let attachment) = candidate.phase else { return false }
            return switch (attachment, item.kind) {
            case (.forgeChangeRequest(let forge), .changeRequest): forge.number == item.number
            case (.forgeIssue(let forge), .issue): forge.number == item.number
            default: false
            }
        }) {
            // Toggling an attached row off is a removal too: the URL may stay in the text.
            forgeAutoAttach.markRemoved(existing)
            controller.attachmentStore.remove(existing.id, from: store.agentId, store: store)
            return
        }
        guard let attachment = item.asAttachment else { return }
        controller.attachmentStore.addForge(attachment, to: store.agentId, store: store)
    }

    // MARK: Keyboard

    /// The stable object the drawer compares when the composer installs or removes its dictation
    /// and voice chords: the conversation's controller, or the draft itself.
    private var keyboardOwner: AnyObject? {
        if let controller { return controller }
        return draftSession
    }

    /// ⌘D and ⇧⌘D belong to the composer that is on screen (upstream's `message-input.action`
    /// bindings), so the composer hands the shell their handlers while it is mounted.
    private func installComposerKeyboard() {
        guard let shellDrawer, let owner = keyboardOwner else { return }
        shellDrawer.installComposerActions(
            owner: owner,
            ShellDrawer.ComposerKeyboardActions(
                toggleDictation: { self.toggleDictationShortcut() },
                toggleVoice: { self.toggleVoiceShortcut() }))
    }

    /// Escape on the draft screen. `ChatScreen` owns the conversation's Escape (full-screen
    /// exit, dictation, interrupt), but the draft mounts the same composer with no such screen:
    /// without this, Escape would leave live dictation running behind its own overlay. The
    /// full-screen editor leaves first, then dictation cancels; anything else falls through to
    /// the shell's own Escape.
    private func installDraftEscape() {
        guard isDraft, let shellDrawer, let draft = draftSession else { return }
        shellDrawer.installEscapeHandler(owner: draft) {
            if self.showDraftFullScreen {
                self.showDraftFullScreen = false
                return true
            }
            guard self.draftDictation.isListening || self.draftDictation.isStarting else {
                return false
            }
            self.draftDictation.stop(keepingDraft: true)
            return true
        }
    }

    /// A chord pressed in the full-screen editor: close the cover and run the chord on
    /// `onDismiss`. Upstream exits fullscreen before the action too (`composer/input/input.tsx`
    /// :988 voice, :1014 dictation), and the picker cannot present from under the cover.
    private func exitFullScreen(_ chord: FullScreenChord) {
        pendingFullScreenChord = chord
        fullScreenComposerBinding.wrappedValue = false
    }

    /// The chord that closed the full-screen editor, now that the cover is gone.
    private func runPendingFullScreenChord() {
        guard let chord = pendingFullScreenChord else { return }
        pendingFullScreenChord = nil
        switch chord {
        case .model: toggleModelPicker()
        case .effort: cycleEffort()
        case .mode: cycleMode()
        case .dictation: _ = toggleDictationShortcut()
        case .voice: _ = toggleVoiceShortcut()
        }
    }

    /// ⌘D (upstream `dictation-toggle`): start dictation, or confirm the transcript and send it.
    private func toggleDictationShortcut() -> Bool {
        guard let dictation = activeDictation, !voiceActiveForAgent, voice?.phase != .starting
        else { return false }
        if dictation.isListening {
            dictation.stop(keepingDraft: true)
            send()
        } else {
            dictation.toggle(currentDraft: text)
        }
        return true
    }

    /// ⇧⌘D (upstream `voice-toggle`): start voice mode, or stop it when it is already live. The
    /// primary button's tap is the mute toggle (`handleVoicePress`); this chord is start/stop.
    private func toggleVoiceShortcut() -> Bool {
        // Upstream returns while a start/stop is in flight (`input.tsx:985`); the tap's button
        // is disabled on the same flag (`primaryIsEnabled`), so the chord must not send a
        // second `SetVoiceModeRequest` either.
        guard let store, let voice, controller != nil, !voice.isVoiceSwitching else {
            return false
        }
        if voice.isVoiceMode(for: store.agentId) {
            Task { _ = await voice.stop() }
            return true
        }
        startVoiceMode()
        return true
    }

    // MARK: Cycles

    /// ⌘/ (upstream `model-toggle`): opens the model picker — the agent sheet in a conversation,
    /// the draft's settings sheet before it exists.
    private func toggleModelPicker() {
        focused = false
        if controller != nil {
            controller?.sheet = .controls
        } else {
            showDraftControls = true
        }
    }

    /// ⇧⌘/ (upstream `effort-cycle`): advances to the next thinking level shown by the picker.
    private func cycleEffort() {
        if let draft = draftSession, let catalog = draftHost?.agentControl {
            guard let provider = draft.providerId, let modelId = draft.modelId else { return }
            let ids = catalog.thinkingOptions(forProvider: provider, modelId: modelId).map(\.id)
            guard let next = Self.nextChoice(ids, current: draft.thinkingOptionId) else { return }
            draft.selectThinking(next)
            return
        }
        guard let store, let agent = store.agent,
            let catalog = controller?.session.agentControl, let modelId = agent.model
        else { return }
        let current = agent.effectiveThinkingOptionId ?? agent.thinkingOptionId
        // Include the resolved level even when the model's list omits it, so the chord cycles
        // from where the agent actually is (upstream 08298dcc10).
        let options = ThinkingOptionResolution.thinkingOptions(
            catalog.thinkingOptions(forProvider: agent.provider, modelId: modelId),
            including: current)
        let ids = options.map(\.id)
        guard let next = Self.nextChoice(ids, current: current) else { return }
        Task { await store.setThinking(next) }
    }

    /// ⇧⇥ (upstream `mode-cycle`): advances to the next agent mode the agent offers.
    private func cycleMode() {
        if let draft = draftSession, let catalog = draftHost?.agentControl {
            guard let provider = draft.providerId else { return }
            let ids = catalog.modes(forProvider: provider).map(\.id)
            guard let next = Self.nextChoice(ids, current: draft.modeId) else { return }
            draft.selectMode(next)
            return
        }
        guard let store, let agent = store.agent,
            let catalog = controller?.session.agentControl
        else { return }
        let modes = agent.availableModes.isEmpty
            ? catalog.modes(forProvider: agent.provider) : agent.availableModes
        guard let next = Self.nextChoice(modes.map(\.id), current: agent.currentModeId) else {
            return
        }
        Task { await store.setMode(next) }
    }

    /// Upstream `resolveNextChoiceId`: the option after the current one, wrapping; with nothing
    /// selected it starts from the first, so the first press picks the second option. Nil when
    /// there is nothing to cycle.
    private static func nextChoice(_ ids: [String], current: String?) -> String? {
        guard ids.count > 1 else { return nil }
        let index = current.flatMap { ids.firstIndex(of: $0) } ?? 0
        return ids[(index + 1) % ids.count]
    }

    // MARK: Voice

    private func toggleVoiceMode() {
        guard let store, let voice else { return }
        if voice.isVoiceMode(for: store.agentId) {
            voice.setMuted(!voice.isMuted)
            return
        }
        startVoiceMode()
    }

    /// Starts the realtime lane for the open agent, with the same refusals as the tap.
    private func startVoiceMode() {
        guard let store, let controller, let voice else { return }
        if store.isRunning {
            controller.showToast("Interrupt the agent before starting voice mode")
            return
        }
        Haptics.selection()
        // SPEC §15: the entrance is spoken at the tap, inside the 2.0 s capture discard, so it
        // cannot leak into the transcript.
        AccessibilityNotification.Announcement("Voice mode on").post()
        VoiceLog.log.info("lane: start requested for \(store.agentId, privacy: .public)")
        Task {
            let ok = await voice.start(agentId: store.agentId)
            VoiceLog.log.info("lane: start returned \(ok)")
            if !ok {
                if voice.missingModelIds.isEmpty {
                    controller.showToast(voice.error ?? "Voice mode is not available.")
                } else {
                    controller.showToast(
                        "Voice needs models that aren't downloaded. Download them in Settings → Voice.")
                }
            }
        }
    }

    // MARK: Slash and mentions

    // MARK: Expand and mascot

    /// The tall draft's expand control (`ComposerExpandButton`).
    private func expandComposer() {
        if controller != nil {
            controller?.showFullScreenComposer = true
        } else {
            showDraftFullScreen = true
        }
    }

    @ViewBuilder private var mascotCrab: some View {
        if let controller, mascotEnabled {
            MascotCrab(controller: controller, store: store)
        }
    }

    @AppStorage(PaseoSettingsKeys.mascot) private var mascotEnabled = true
}
#endif
