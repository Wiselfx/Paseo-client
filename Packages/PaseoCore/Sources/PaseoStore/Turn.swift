import Foundation
import PaseoProtocol

/// One exchange: what you asked, the work the agent did, and what it said.
/// This is the unit the chat renders; see ARCHITECTURE.md "The turn".
public struct Turn: Sendable, Equatable, Identifiable {
    /// View identity: the id of the turn's first row. Stable while the turn streams and when a
    /// pending user message is confirmed (rows keep their ids; see `TimelineRow.id`).
    public var id: String
    /// The daemon's turn id. Nil for a turn that is only a pending message so far, or for rows
    /// the daemon sent without one.
    public var turnId: String?
    /// The row whose item is `.userMessage`, if the turn starts with one. Not repeated in `segments`.
    public var userMessage: TimelineRow?
    /// Everything after the user message, in order.
    public var segments: [Segment]
    public var phase: Phase
    /// Timestamp of the turn's first row.
    public var startedAt: Date?
    /// Timestamp of the turn's last row. Nil while running.
    public var endedAt: Date?
    /// The turn's file changes (G6 C11), or nil when it changed nothing. Computed
    /// with the turn, so the incremental tail rebuild recomputes only rebuilt turns.
    public var changeSummary: TurnChangeSummary? = nil
    /// The turn's todo/plan state (Phase C §9.2), or nil when the turn has neither.
    /// An O(rows) scan with no parsing, so it runs on every rebuild — including the
    /// running tail — and the card updates live.
    public var todoState: TurnTodoState? = nil
    /// The provider's label/value stats for this turn (CH20), stamped on the footer anchor row:
    /// the turn's last assistant message, else its last tool call. Empty when the provider
    /// reported none, which hides the footer's stats button.
    public var turnMetrics: [AgentMetric] = []

    public enum Phase: Sendable, Equatable {
        case running
        case completed
        /// The turn contains an `.error` item; carries its message.
        case failed(String)
    }

    public enum Segment: Sendable, Equatable, Identifiable {
        /// A run of consecutive reasoning and tool-call rows: the collapsible
        /// "2 thoughts, 1 tool call" group.
        case work(WorkGroup)
        /// An assistant message.
        case prose(TimelineRow)
        case todo(TimelineRow)
        /// Error, notification, compaction, a spoken message, plugin or unknown items.
        case notice(TimelineRow)

        public var id: String {
            switch self {
            case .work(let group): "work:\(group.rows.first?.id ?? "")"
            case .prose(let row), .todo(let row), .notice(let row): row.id
            }
        }
    }

    public struct WorkGroup: Sendable, Equatable {
        /// Only `.reasoning` and `.toolCall` rows.
        public var rows: [TimelineRow]
        public var thoughtCount: Int { rows.count { if case .reasoning = $0.item { true } else { false } } }
        public var toolCallCount: Int { rows.count { if case .toolCall = $0.item { true } else { false } } }
        /// True while any tool call in the group is still running.
        public var isActive: Bool {
            rows.contains { if case .toolCall(let call) = $0.item { !call.status.isTerminal } else { false } }
        }
    }

    /// Wall-clock length of the turn, for "Completed in 4s". Nil while running.
    public var duration: TimeInterval? {
        guard let startedAt, let endedAt else { return nil }
        return endedAt.timeIntervalSince(startedAt)
    }
}

/// Groups timeline rows into turns. Pure and cheap enough to run on every change.
///
/// IMPLEMENTATION TICKET: docs/tickets/T3-turn-builder.md
public enum TurnBuilder {
    /// - Parameter activeTurnId: the agent's `activeTurn?.turnId`. That turn is `.running`.
    public static func turns(from rows: [TimelineRow], activeTurnId: String?) -> [Turn] {
        var turns: [Turn] = []
        var draft: TurnDraft?

        func closeDraft() {
            guard var current = draft else { return }
            current.flushWork()
            turns.append(current.finish(activeTurnId: activeTurnId))
            draft = nil
        }

        for row in rows {
            // Grouping key: the daemon's turn id; rows without one join the current turn.
            // A row that opens a turn without one always starts a new turn: a user message just
            // sent (not confirmed), or the daemon's provider_switch marker, which the wire
            // carries with no turn id. Folding the marker into the previous turn would set that
            // turn's `endedAt` to the switch time and stretch "Worked for" across the idle gap.
            let startsOwnTurn = row.turnId == nil && Self.opensUntrackedTurn(row.item)
            let key: String
            if let turnId = row.turnId {
                key = turnId
            } else if let current = draft, !startsOwnTurn {
                key = current.key
            } else {
                key = "untracked:\(row.id)"
            }

            if draft == nil || draft?.key != key {
                closeDraft()
                draft = TurnDraft(key: key, turnId: row.turnId, id: row.id)
            }
            draft?.add(row)
        }
        closeDraft()
        return turns
    }

    /// Items that open their own turn when the daemon sends no turn id. A provider switch is a
    /// turn trigger upstream (`protocol/src/timeline-turn.ts:25-37`), like a user message.
    private static func opensUntrackedTurn(_ item: TimelineItem) -> Bool {
        switch item {
        case .userMessage, .providerSwitch: true
        default: false
        }
    }
}

/// Accumulates one turn while rows are walked in order.
private struct TurnDraft {
    /// Grouping key while walking rows.
    var key: String
    var turnId: String?
    /// The first row's id.
    var id: String

    init(key: String, turnId: String?, id: String) {
        self.key = key
        self.turnId = turnId
        self.id = id
    }

    private var rows: [TimelineRow] = []
    private var userMessage: TimelineRow?
    private var segments: [Turn.Segment] = []
    private var workRows: [TimelineRow] = []

    mutating func add(_ row: TimelineRow) {
        let isFirst = rows.isEmpty
        rows.append(row)

        if isFirst, case .userMessage = row.item {
            userMessage = row
            return
        }

        switch row.item {
        case .reasoning:
            workRows.append(row)
        case .toolCall(let call) where call.spokenText != nil:
            // A spoken message is content, not work: upstream leaves `speak` out of tool groups
            // and draws it inline in the order the agent said it. It also ends the run of work
            // on either side, so the groups before and after stay separate.
            flushWork()
            segments.append(.notice(row))
        case .toolCall(let call):
            // A pending plan is owned by the approval UI (upstream `projection.ts:27-37`);
            // showing it here too would double the proposal. The row stays in `rows`, so
            // once it settles the card appears at its original position.
            if case .plan = call.detail, call.status == .running { return }
            workRows.append(row)
        case .assistantMessage:
            flushWork()
            segments.append(.prose(row))
        case .todo:
            flushWork()
            segments.append(.todo(row))
        default:
            flushWork()
            segments.append(.notice(row))
        }
    }

    mutating func flushWork() {
        guard !workRows.isEmpty else { return }
        segments.append(.work(Turn.WorkGroup(rows: workRows)))
        workRows = []
    }

    func finish(activeTurnId: String?) -> Turn {
        let isRunning = turnId != nil && turnId == activeTurnId
        let startedAt = rows.first.flatMap { PaseoDate.parse($0.timestamp) }
        let endedAt = isRunning ? nil : rows.last.flatMap { PaseoDate.parse($0.timestamp) }

        let phase: Turn.Phase
        if isRunning {
            phase = .running
        } else if let errorMessage = rows.lazy.compactMap({ row -> String? in
            if case .error(let message) = row.item { return message }
            return nil
        }).first {
            phase = .failed(errorMessage)
        } else {
            phase = .completed
        }

        var finished = Turn(id: id, turnId: turnId, userMessage: userMessage, segments: segments, phase: phase, startedAt: startedAt, endedAt: endedAt)
        // The card only shows at turn end: a running tail is rebuilt on every stream
        // event, so parsing its diffs here would cost O(diff size) per token on main.
        finished.changeSummary = isRunning ? nil : TurnChangeSummary.summarize(turn: finished)
        finished.todoState = TurnTodoState.reduce(turn: finished)
        // Read from the anchor row unconditionally: the footer only draws on a finished turn,
        // and a snapshot applied later in the same turn event can briefly flip the phase back.
        finished.turnMetrics = footerAnchorMetrics()
        return finished
    }

    /// The completed turn's metrics live on its footer anchor, so a turn shows the stats of the
    /// row the daemon stamped — the same one the live event stamps (upstream
    /// `timeline/turn-metrics.ts:23-39`). The last assistant message wins over a trailing tool
    /// call; a tool-call-only turn uses its last tool call.
    private func footerAnchorMetrics() -> [AgentMetric] {
        if let assistant = rows.last(where: { row in
            if case .assistantMessage = row.item { true } else { false }
        }) {
            return assistant.turnMetrics
        }
        if let last = rows.last, case .toolCall = last.item { return last.turnMetrics }
        return []
    }
}

/// Daemon timestamps are ISO-8601 with fractional seconds (`2026-11-08T20:56:19.869Z`).
public enum PaseoDate {
    /// Parsing through `FormatStyle` costs tens of microseconds a call, and the sidebar parses every
    /// agent's two stamps on each of its passes, a user bubble parses its stamp on each body (W1).
    /// The same strings come back every time, so the answer is remembered (bounded; a miss is parsed
    /// and stored, an unparsable string is stored as nil too).
    private static let cache = Cache()

    public static func parse(_ string: String) -> Date? {
        if let cached = cache.value(for: string) { return cached.date }
        let date = parseUncached(string)
        cache.store(date, for: string)
        return date
    }

    static func parseUncached(_ string: String) -> Date? {
        if let date = try? Date(string, strategy: .iso8601.year().month().day().time(includingFractionalSeconds: true)) {
            return date
        }
        return try? Date(string, strategy: .iso8601)
    }

    private struct Entry { let date: Date? }

    private final class Cache: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String: Entry] = [:]
        private let limit = 4096

        fileprivate func value(for key: String) -> Entry? {
            lock.lock()
            defer { lock.unlock() }
            return entries[key]
        }

        fileprivate func store(_ date: Date?, for key: String) {
            lock.lock()
            defer { lock.unlock() }
            if entries.count >= limit { entries.removeAll(keepingCapacity: true) }
            entries[key] = Entry(date: date)
        }
    }
}
