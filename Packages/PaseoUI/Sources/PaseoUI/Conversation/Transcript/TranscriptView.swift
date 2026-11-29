#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The conversation's timeline.
///
/// SwiftUI builds the content as values (`TranscriptModel`: one `TurnRow` per turn plus the trailing
/// cards) and measures the bars; `TranscriptEngine` owns the `UICollectionView` that shows them and
/// every scroll rule: following the tail, the send, "Back to the end", older history, jumps and find.
///
/// **Reads:** `store.turns`, the trailing cards' emptiness, `store.phase` (in `TranscriptStates`), `controller.find`
/// (open/match/flash), `controller.actions.availability`, `store.canceledTurnIds`, and the landing line.
/// **Writes** (through the engine, only when a boundary flips): `controller.isFollowing`,
/// `controller.backToEnd`, `controller.headerHidden`.
struct TranscriptView: View {
    @Bindable var store: ConversationStore
    let controller: ChatController

    /// The landing line's fade (`turn-nav.css:155-194`).
    static let landingDuration: TimeInterval = 1.4
    /// How long the rail stays up after the last scroll frame.
    static let turnNavIdleDuration: TimeInterval = 1.5
    /// Upstream's fixed history-start slot (strategy-native.tsx:69-74).
    static let historyStartSlotHeight: CGFloat = 32
    /// Turns warmed ahead of the first render.
    static let warmupTurns = 16

    @State private var engine = TranscriptEngine()
    /// The transcript's height with the keyboard down (E3b): rich media and the process cap read it,
    /// so the keyboard's arrival never resizes every capped block. Grows for one width; a width change
    /// resets it.
    @State private var stableViewportHeight: CGFloat = 0
    @State private var stableViewportWidth: CGFloat = 0

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.shellDrawer) private var shellDrawer
    @Environment(\.toast) private var toast
    @Environment(\.codeSizeStep) private var codeSizeStep
    @Environment(\.surfaceFlags) private var surfaceFlags
    @Environment(\.artifactZoomNamespace) private var artifactZoom
    /// Settings → General → Layout: the reading-column cap. nil means Full.
    @AppStorage(ClaudeContentWidth.storageKey) private var contentWidthRaw =
        ClaudeContentWidth.defaultRaw

    private var contentMaxWidth: CGFloat? {
        ClaudeContentWidth.maxWidth(contentWidthRaw)
    }

    var body: some View {
        let _ = PaseoPerf.body("Transcript")
        let model = makeModel()
        GeometryReader { proxy in
            TranscriptCollectionHost(
                engine: engine, store: store, controller: controller, model: model,
                environment: cellEnvironment(
                    width: proxy.size.width, height: proxy.size.height,
                    insets: proxy.safeAreaInsets),
                insets: proxy.safeAreaInsets
            )
            .ignoresSafeArea()
        }
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            updateStableViewport(size)
        }
        .overlay {
            if showsStates { TranscriptStates(store: store, controller: controller) }
        }
        .overlay(alignment: .trailing) {
            TranscriptRail(store: store, controller: controller, engine: engine)
        }
        .background { TranscriptEnvironmentRelay(ui: engine.ui) }
        .onChange(of: controller.find.isOpen) { _, isOpen in
            if isOpen { engine.findOpened() } else { engine.findClosed() }
        }
        .onChange(of: controller.find.jump) { _, jump in
            guard let jump else { return }
            controller.find.jump = nil
            engine.scrollToMatch(jump)
        }
        .onChange(of: controller.pendingJump) { _, jump in
            guard let jump else { return }
            controller.pendingJump = nil
            engine.jumpToTurn(jump.id)
        }
        .onChange(of: controller.endScrollRequest) { _, _ in engine.endScrollRequested() }
        .onChange(of: controller.sendEndRequest) { _, _ in engine.followEndAfterSend() }
        .onChange(of: controller.jumpToEndRequest) { _, _ in engine.returnToEnd() }
        // The layout computes cell frames, so the cap reaches it through the engine, not the
        // environment. `initial` applies the stored setting before the first scroll settles.
        .onChange(of: contentWidthRaw, initial: true) { _, _ in
            engine.setContentMaxWidth(contentMaxWidth)
        }
        // The newest turns' prose is split, parsed and highlighted off the main actor before their
        // first render (`ProseWarmup`).
        .task(id: store.turns.isEmpty) {
            guard !store.turns.isEmpty else { return }
            ProseWarmup.startForOpen(store: store, limit: Self.warmupTurns)
        }
        // Opening the conversation is deliberate focus: refresh the track list now (list events
        // aren't replayed), exactly like a reconnect does.
        .task {
            await store.subagents.load()
            await store.backgroundWork.load()
        }
    }

    /// The content as values. O(turns) with cheap comparisons: unchanged turns share storage, so
    /// the engine's equality checks stop at the first field.
    private func makeModel() -> TranscriptModel {
        let turns = store.turns
        let lastId = turns.last?.id
        let findSeq = controller.find.isOpen ? controller.find.rowSeq : nil
        let flashSeq = controller.find.isOpen ? controller.find.flash : nil
        let availability = controller.actions.availability
        let actions = controller.actions
        let landing = engine.ui.landingTurnId
        let canceled = store.canceledTurnIds
        var model = TranscriptModel()
        model.items.reserveCapacity(turns.count + 4)
        model.entries.reserveCapacity(turns.count + 4)
        model.items.append(.historyStart)
        model.entries.append(.historyStart)
        for turn in turns {
            model.items.append(.turn(turn.id))
            model.entries.append(
                .turn(
                    TurnRow(
                        turn: turn,
                        availability: availability,
                        isLatest: turn.id == lastId,
                        findSeq: findSeq.flatMap { turn.containsRow(seqEnd: $0) ? $0 : nil },
                        flashSeq: flashSeq.flatMap { turn.containsRow(seqEnd: $0) ? $0 : nil },
                        isLanding: turn.id == landing,
                        actions: actions,
                        isCanceled: turn.turnId.map { canceled.contains($0) } ?? false)))
        }
        if !store.pendingPermissions.isEmpty {
            model.items.append(.permissions)
            model.entries.append(.permissions)
        }
        if !store.permissionResolvedLines.isEmpty {
            model.items.append(.resolvedPermissions)
            model.entries.append(.resolvedPermissions)
        }
        if store.backgroundWork.hasRunningItems {
            model.items.append(.backgroundWork)
            model.entries.append(.backgroundWork)
        }
        return model
    }

    private func cellEnvironment(
        width: CGFloat, height: CGFloat, insets: EdgeInsets
    ) -> TranscriptCellEnvironment {
        // The layout sizes cells from the collection view's full width less its horizontal safe
        // area; use the same `available` here or `richProseWidth`/reconfiguration disagree with
        // the frames whenever the insets are non-zero (landscape).
        let available = max(width - insets.leading - insets.trailing, 1)
        return TranscriptCellEnvironment(
            store: store,
            controller: controller,
            history: engine.history,
            engine: engine,
            ui: engine.ui,
            rowFrames: engine.rowFrames,
            openURL: engine.openURL(for: controller),
            column: max(available - 2 * sideInset(for: available), 0),
            viewport: stableViewportHeight > 0 ? stableViewportHeight : height,
            toast: toast,
            shellDrawer: shellDrawer,
            surfaceFlags: surfaceFlags,
            codeSizeStep: codeSizeStep,
            artifactZoom: artifactZoom,
            dynamicType: String(describing: dynamicTypeSize))
    }

    /// The side margin the layout gives a cell at this width, so the environment's `column` and
    /// the layout's frames agree.
    private func sideInset(for width: CGFloat) -> CGFloat {
        TranscriptLayout.sideInset(for: width, maxContentWidth: contentMaxWidth)
    }

    /// Keyboard-independent viewport height: the keyboard and a growing composer only shrink the
    /// transcript, and ignoring a shrink keeps every cap fixed through focus changes.
    private func updateStableViewport(_ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        if abs(size.width - stableViewportWidth) >= 1 {
            stableViewportWidth = size.width
            stableViewportHeight = size.height
        } else if size.height - stableViewportHeight >= 1 {
            stableViewportHeight = size.height
        }
    }

    /// Loading, empty or failed: nothing in the transcript to show. O(1), two emptiness checks.
    private var showsStates: Bool {
        store.turns.isEmpty && store.pendingPermissions.isEmpty
    }
}
#endif
