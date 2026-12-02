#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// One turn: your bubble, the work header, the work, the answer.
///
/// A finished turn folds its work behind one line that says what the work did and how long it
/// took (`TurnOutcomeLine`); one tap opens it. The answer (the turn's last message) always stays
/// on the page, wherever it sits among the work. In `Collapse turns` mode (Settings → General →
/// Chat) older turns also drop their copy / fork footer. Find opens whatever holds a match.
struct ClaudeTurnView: View {
    let turn: Turn
    let onMarkdown: (MarkdownAction) -> Void
    /// The seqEnd of the match flash this row should paint, if any.
    var highlightedSeq: Int?
    /// The seqEnd of the current match; work groups containing it expand.
    var findTarget: Int?
    /// Called with an absolute path when the reader taps a filename in a Read/Edit/Write row.
    var onOpenFile: ((String) -> Void)?
    /// The scopes the rewind menu offers on your bubbles; empty hides it (M7d).
    var rewindChoices: [RewindScope] = []
    /// Called with (scope, messageId); the transcript presents the confirmation dialog.
    var onRewind: ((RewindScope, String) -> Void)? = nil
    /// Fork, with the target menu (V1): called with the chosen target and the row to pin the
    /// boundary at. Nil hides the menu — no host support, or nothing to fork from.
    var onFork: ((ClaudeForkTarget, TimelineRow) async -> Void)? = nil
    /// The running turn's fork. No boundary: the whole timeline as it stands, partially streamed
    /// answer included (upstream `turn-footer.tsx:38-46`). Nil hides it.
    var onForkInFlight: ((ClaudeForkTarget) async -> Void)? = nil
    /// A rewind is in flight: the rewind items on your bubbles are locked (upstream
    /// `rewind-menu.tsx` `isLocked`, fed by `use-rewind-agent-mutation.ts` `isPending`).
    var rewindInFlight: Bool = false
    /// The fork menu offers "Fork in a new workspace" beside the tab target.
    var canForkWorkspace: Bool = false
    /// False for every turn except the most recent one; only that turn never collapses.
    var isLatestTurn: Bool = true
    /// The user stopped this turn (`ConversationStore.canceledTurnIds`): it says "Stopped after …"
    /// instead of a completion time. The parent reads the store and passes the flag; the row never
    /// reads the store (N5 A).
    var isCanceled: Bool = false

    /// Nil until the reader taps, so the default can follow the turn's phase.
    @State private var userExpanded: Bool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ChatDisplayMode.storageKey) private var chatDisplay = ChatDisplayMode.full.rawValue

    var isRunning: Bool { turn.phase == .running }
    /// The work is shown while it runs, when the reader opened it, and when the current find match lives
    /// in it (upstream `view.tsx:687`: find reveals a match inside a collapsed turn by opening the turn
    /// first). A match in the prompt or in the answer needs no opening.
    var isExpanded: Bool { userExpanded ?? (isRunning || findTargetsWork) }

    /// True when the find match is a row of the work (an assistant message before the answer, a tool
    /// call, a thought), which the folded turn does not draw.
    var findTargetsWork: Bool {
        guard let seq = findTarget else { return false }
        let answerId = lastProse?.id
        for segment in turn.segments where segment.id != answerId {
            switch segment {
            case .work(let group):
                if group.rows.contains(where: { $0.seqStart <= seq && seq <= $0.seqEnd }) { return true }
            case .prose(let row), .todo(let row), .notice(let row):
                if row.seqStart <= seq, seq <= row.seqEnd { return true }
            }
        }
        return false
    }

    /// The turn's last message, wherever it sits: a turn that ends on a tool call still keeps
    /// what it last said on the page when it folds (it used to fold that away with the work).
    var lastProse: TimelineRow? {
        for segment in turn.segments.reversed() {
            if case .prose(let row) = segment { return row }
        }
        return nil
    }

    /// The answer of a finished turn: the fork boundary.
    var finalProse: TimelineRow? { isRunning ? nil : lastProse }

    /// The answer, shown after the turn completes and while it runs with its work shown.
    /// Running with the work folded keeps the streaming prose hidden.
    var answerProse: TimelineRow? {
        !isRunning || isExpanded ? lastProse : nil
    }

    /// The segments the full turn draws, in one `ForEach` keyed by segment id (W1). Opened, that is
    /// every segment; folded, the rows that stay visible plus the answer. Before, the answer had a
    /// slot of its own outside the work stack, so a streamed message was destroyed and rebuilt —
    /// every markdown piece and code block, its unrevealed backlog painted at once — the moment a
    /// tool call followed it and it moved into the stack.
    var shownSegments: [Turn.Segment] {
        if isExpanded { return turn.segments }
        let answerId = answerProse?.id
        // In document order: messages you sent mid-turn and compaction markers never fold away
        // (upstream `turn-collapse/model.ts:102` `staysVisibleWhenCollapsed`), nor does the answer.
        return turn.segments.filter { segment in
            if segment.id == answerId { return true }
            guard case .notice(let row) = segment else { return false }
            switch row.item {
            case .userMessage, .compaction, .providerSwitch: return true
            case .toolCall(let call):
                // A spoken message after the turn's last reply stays on the page: upstream folds
                // only what came before the reply and leaves everything after it visible, and a
                // turn with no reply at all does not fold.
                guard call.spokenText != nil else { return false }
                guard let answer = lastProse else { return true }
                return row.seqStart > answer.seqStart
            default: return false
            }
        }
    }

    /// Whether the turn has anything besides the answer for the header to stand for.
    /// A switch marker is a divider, not work: a marker-only turn shows no fold header (and so
    /// no "Worked for 0s" line); the marker itself stays visible through `shownSegments`.
    var hasWork: Bool {
        let answerId = answerProse?.id
        return turn.segments.contains { segment in
            guard segment.id != answerId else { return false }
            if case .notice(let row) = segment, case .providerSwitch = row.item { return false }
            return true
        }
    }

    var showsHeader: Bool { isRunning || hasWork }

    var chatDisplayMode: ChatDisplayMode {
        ChatDisplayMode(rawValue: chatDisplay) ?? .full
    }

    /// `collapseTurns` trims older finished turns to prompt, outcome line and answer.
    var showsFooter: Bool {
        guard
            !isRunning,
            hasProse || (onFork != nil && finalProse != nil) || !turn.turnMetrics.isEmpty
        else { return false }
        return chatDisplayMode != .collapseTurns || isLatestTurn
    }

    var body: some View {
        let _ = PaseoPerf.body("TurnView")
        let _ = PaseoPerf.why(Self.self)
        fullTurn
            .paseoFeedback(.selection, trigger: userExpanded) { _, new in new != nil }
    }

    private var fullTurn: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let row = turn.userMessage, case .userMessage(let message) = row.item {
                TurnPrompt(
                    row: row, message: message,
                    rewindChoices: rewindChoices, rewindInFlight: rewindInFlight,
                    isHighlighted: highlightedSeq == row.seqEnd, onRewind: onRewind)
            }
            if showsHeader { header }
            // One stack, keyed by segment, for the work and the answer alike: a message keeps its
            // views whether it is the newest segment, settles above a tool call that follows it,
            // or stays as the answer when the finished turn folds its work away.
            ForEach(shownSegments) { segment in
                if !isExpanded, case .notice(let row) = segment {
                    ClaudeVisibleRow(row: row, highlightedSeq: highlightedSeq)
                } else {
                    // Equal segments skip their body (`ClaudeSegmentView ==`), so a streamed token
                    // re-runs only the segment that changed.
                    ClaudeSegmentView(
                        segment: segment, turnIsRunning: isRunning,
                        isTail: isRunning && segment.id == turn.segments.last?.id,
                        onMarkdown: onMarkdown,
                        highlightedSeq: highlightedSeq, findTarget: findTarget,
                        onOpenFile: onOpenFile)
                        .equatable()
                        .transition(.opacity.combined(with: .offset(y: -2)))
                }
            }
            if let todoState = turn.todoState {
                // One card per turn for its todos and plan (live while running).
                TurnTodoCard(state: todoState).equatable()
            }
            if !isRunning, let summary = turn.changeSummary {
                // The turn's file changes close the turn, after the final prose.
                TurnChangesCard(summary: summary, turnID: turn.id).equatable()
            }
            if showsFooter {
                HStack(spacing: 17) {
                    if hasProse {
                        ClaudeCopyButton(text: copyText, label: "Copy response", copiesMarkdown: true)
                    }
                    if let onFork, let forkTarget = finalProse {
                        ClaudeForkMenu(allowsWorkspace: canForkWorkspace) { target in
                            await onFork(target, forkTarget)
                        }
                    }
                    if !turn.turnMetrics.isEmpty {
                        // Upstream puts the stats after copy and fork (`turn-footer.tsx:153-190`).
                        TurnMetricsButton(metrics: turn.turnMetrics)
                    }
                    if let footerDurationLabel {
                        // Upstream's footer closes with the duration label (`message.tsx`
                        // AssistantTurnFooter). A turn with work already shows its time in the
                        // outcome line above, so this fills the answer-only case.
                        Text(footerDurationLabel)
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 2)
            }
        }
        .onChange(of: turn.phase) { _, phase in
            // A finished turn folds itself away; the answer stays on the page. The fold is one
            // unanimated step: UIKit resizes the transcript cell in the same pass, so an animation
            // here would run on a second clock and look detached. Only the reader's tap animates.
            if phase != .running {
                userExpanded = nil
            }
        }
    }

    var copyText: String {
        var parts: [String] = []
        for segment in turn.segments {
            if case .prose(let row) = segment, case .assistantMessage(let message) = row.item {
                parts.append(message.text)
            }
        }
        return parts.joined(separator: "\n\n")
    }

    /// The work header. A running turn gets the fork menu inline (`turn-footer.tsx:139-166`);
    /// the fold toggle shrinks to the status line so the menu's own taps never reach it.
    @ViewBuilder var header: some View {
        if isRunning {
            HStack(spacing: 8) {
                Button { toggleWork() } label: {
                    HStack(spacing: 8) {
                        ClaudeLiveStatusLine(turn: turn)
                        Spacer(minLength: 0)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
                .accessibilityHint(
                    isExpanded ? "Collapses the work in this turn" : "Shows the work in this turn")
                if let onForkInFlight {
                    ClaudeForkMenu(allowsWorkspace: canForkWorkspace) { target in
                        await onForkInFlight(target)
                    }
                }
                ClaudeChevron(expanded: isExpanded)
            }
        } else {
            Button { toggleWork() } label: {
                HStack(spacing: 8) {
                    switch turn.phase {
                    case .running:
                        ClaudeLiveStatusLine(turn: turn)
                    case .completed:
                        // What the work did and how long it took, behind a clock (user
                        // directive), in the one line that also opens the work.
                        let summary = TurnSummary(turn: turn).overviewLabel
                        TurnOutcomeLine(
                            summary: summary.isEmpty ? nil : summary,
                            duration: turn.duration, isCanceled: isCanceled)
                        Spacer(minLength: 0)
                    case .failed(let message):
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .font(.paseo(.callout))
                            .foregroundStyle(Palette.failureInk)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    ClaudeChevron(expanded: isExpanded)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(
                isExpanded ? "Collapses the work in this turn" : "Shows the work in this turn")
        }
    }

    /// Whether the turn said anything: what Copy needs, without joining the whole reply per pass.
    var hasProse: Bool {
        turn.segments.contains { segment in
            guard case .prose(let row) = segment, case .assistantMessage(let message) = row.item
            else { return false }
            return !message.text.isEmpty
        }
    }

    /// The footer's duration label. Upstream always prints "Worked for …" in the turn footer
    /// (`message.tsx` AssistantTurnFooter); this app already puts the time in the outcome line,
    /// so the label fills the answer-only case where no outcome line exists. No ended-time swap.
    var footerDurationLabel: String? {
        guard !isRunning, !hasWork, let duration = turn.duration else { return nil }
        let short = DurationText.short(duration)
        return isCanceled ? "Stopped after \(short)" : DurationText.workedFor(duration)
    }

    func toggleWork() {
        withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
            userExpanded = !isExpanded
        }
    }
}
#endif
