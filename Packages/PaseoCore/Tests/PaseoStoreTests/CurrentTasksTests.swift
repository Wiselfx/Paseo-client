import Foundation
import Testing

@testable import PaseoProtocol
@testable import PaseoStore

/// CP43: the composer's task pill shows the agent's latest todo snapshot across turns, not only
/// the running one. Upstream `session-store.ts` `latestTasksFromStream` / `updateAgentTasks`.
struct CurrentTasksTests {
    private func todo(_ text: String, completed: Bool = false, status: String? = nil)
        -> TimelineItem.TodoList.Todo
    {
        TimelineItem.TodoList.Todo(
            text: text, completed: completed, id: nil, status: status, activeForm: nil)
    }

    private func row(id: String, turnId: String, seq: Int, item: TimelineItem) -> TimelineRow {
        TimelineRow(
            id: id, turnId: turnId, item: item,
            timestamp: "2026-01-01T00:00:00Z", seqStart: seq, seqEnd: seq)
    }

    private func userRow(id: String, turnId: String, seq: Int) -> TimelineRow {
        row(
            id: id, turnId: turnId, seq: seq,
            item: .userMessage(TimelineItem.UserMessage(text: "go")))
    }

    private func todoRow(
        id: String, turnId: String, seq: Int, items: [TimelineItem.TodoList.Todo]
    ) -> TimelineRow {
        row(
            id: id, turnId: turnId, seq: seq,
            item: .todo(TimelineItem.TodoList(items: items)))
    }

    private func planRow(id: String, turnId: String, seq: Int, text: String) -> TimelineRow {
        row(
            id: id, turnId: turnId, seq: seq,
            item: .toolCall(
                ToolCall(
                    callId: id, name: "ExitPlanMode", status: .completed,
                    detail: .plan(text: text), error: nil)))
    }

    private func tasks(_ rows: [TimelineRow]) -> [TimelineItem.TodoList.Todo]? {
        ConversationStore.latestTasks(in: TurnBuilder.turns(from: rows, activeTurnId: nil))
    }

    @Test("the newest snapshot wins; a later turn without one keeps it")
    func newestSnapshotWins() {
        let rows = [
            userRow(id: "u1", turnId: "t1", seq: 1),
            todoRow(id: "d1", turnId: "t1", seq: 2, items: [todo("a")]),
            // t2 reported no todos: t1's snapshot still stands.
            userRow(id: "u2", turnId: "t2", seq: 3),
            todoRow(id: "d3", turnId: "t3", seq: 4, items: [todo("b"), todo("c")]),
        ]
        #expect(tasks(rows)?.map(\.text) == ["b", "c"])
    }

    @Test("an empty snapshot clears the list")
    func emptySnapshotClears() {
        let rows = [
            userRow(id: "u1", turnId: "t1", seq: 1),
            todoRow(id: "d1", turnId: "t1", seq: 2, items: [todo("a")]),
            userRow(id: "u2", turnId: "t2", seq: 3),
            todoRow(id: "d2", turnId: "t2", seq: 4, items: []),
        ]
        #expect(tasks(rows)?.isEmpty == true)
    }

    @Test("a newer plan-only turn does not clear the snapshot")
    func planOnlyTurnIsSkipped() {
        let rows = [
            userRow(id: "u1", turnId: "t1", seq: 1),
            todoRow(id: "d1", turnId: "t1", seq: 2, items: [todo("a")]),
            userRow(id: "u2", turnId: "t2", seq: 3),
            planRow(id: "p2", turnId: "t2", seq: 4, text: "later"),
        ]
        #expect(tasks(rows)?.map(\.text) == ["a"])
    }

    @Test("no snapshot anywhere yields nil")
    func noSnapshotIsNil() {
        #expect(tasks([userRow(id: "u1", turnId: "t1", seq: 1)]) == nil)
    }
}
