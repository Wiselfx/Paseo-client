import Foundation
import PaseoProtocol
import Testing

@testable import PaseoStore

/// CH20: provider turn metrics ride the turn's footer anchor row (the last assistant message,
/// else the last tool call) and reach `Turn.turnMetrics` for the footer's stats button.
/// Upstream `protocol/src/messages.ts:5262`, `app/src/timeline/turn-metrics.ts:23-39`.
@Suite struct TurnMetricsTests {
    private func metric(_ label: String, _ value: String) -> AgentMetric {
        AgentMetric(label: label, value: value)
    }

    @Test func pageMetricsReachTheTurn() throws {
        var state = TimelineState()
        state.applyPage(
            try makePage(entryJSONs: [
                """
                {"provider":"claude","item":{"type":"user_message","text":"hi"},"turnId":"t1","timestamp":"2026-11-22T00:00:00.000Z","seqStart":1,"seqEnd":1}
                """,
                """
                {"provider":"claude","item":{"type":"assistant_message","text":"done"},"turnId":"t1","timestamp":"2026-11-22T00:00:01.000Z","seqStart":2,"seqEnd":2,
                 "turnMetrics":[{"label":"Model","value":"opus"},{"label":"Cost","value":"$0.42","tone":"warning"}]}
                """,
            ]))

        let turns = TurnBuilder.turns(from: state.rows, activeTurnId: nil)
        #expect(turns.count == 1)
        #expect(turns[0].turnMetrics.map(\.label) == ["Model", "Cost"])
        #expect(turns[0].turnMetrics.last?.tone == AgentMetricTone.warning)
    }

    @Test func aTurnWithoutMetricsHasNone() throws {
        var state = TimelineState()
        state.applyPage(
            try makePage(entryJSONs: [
                """
                {"provider":"claude","item":{"type":"assistant_message","text":"done"},"turnId":"t1","timestamp":"2026-11-22T00:00:01.000Z","seqStart":1,"seqEnd":1}
                """
            ]))

        #expect(TurnBuilder.turns(from: state.rows, activeTurnId: nil).first?.turnMetrics == [])
    }

    @Test func liveCompletionStampsTheLastAssistantMessage() throws {
        var state = TimelineState()
        state.applyPage(
            try makePage(entryJSONs: [
                """
                {"provider":"claude","item":{"type":"user_message","text":"hi"},"turnId":"t1","timestamp":"2026-11-22T00:00:00.000Z","seqStart":1,"seqEnd":1}
                """,
                """
                {"provider":"claude","item":{"type":"assistant_message","text":"checking"},"turnId":"t1","timestamp":"2026-11-22T00:00:01.000Z","seqStart":2,"seqEnd":2}
                """,
                """
                {"provider":"claude","item":{"type":"tool_call","callId":"c1","name":"Bash","status":"completed","error":null,"detail":{"type":"shell","command":"ls"}},"turnId":"t1","timestamp":"2026-11-22T00:00:02.000Z","seqStart":3,"seqEnd":3}
                """,
            ]))

        let metrics = [metric("Model", "opus"), metric("Cost", "$0.42")]
        // `#expect` evaluates a call inside a closure over a copy, so the mutating stamp runs
        // first and only its result is expected.
        let stamped = state.stampTurnMetrics(metrics, turnId: "t1")
        #expect(stamped)
        // Idempotent: the same metrics do not rewrite the row.
        let restamped = state.stampTurnMetrics(metrics, turnId: "t1")
        #expect(!restamped)
        // The anchor is the last assistant message, not the trailing tool call.
        let assistant = try #require(state.rows.first(where: { row in
            if case .assistantMessage = row.item { true } else { false }
        }))
        #expect(assistant.turnMetrics == metrics)
        #expect(state.rows.last?.turnMetrics.isEmpty == true)

        let turn = try #require(TurnBuilder.turns(from: state.rows, activeTurnId: nil).first)
        #expect(turn.turnMetrics == metrics)
    }

    @Test func aToolCallOnlyTurnAnchorsOnItsToolCall() throws {
        var state = TimelineState()
        state.applyPage(
            try makePage(entryJSONs: [
                """
                {"provider":"claude","item":{"type":"user_message","text":"hi"},"turnId":"t1","timestamp":"2026-11-22T00:00:00.000Z","seqStart":1,"seqEnd":1}
                """,
                """
                {"provider":"claude","item":{"type":"tool_call","callId":"c1","name":"Bash","status":"completed","error":null,"detail":{"type":"shell","command":"ls"}},"turnId":"t1","timestamp":"2026-11-22T00:00:01.000Z","seqStart":2,"seqEnd":2}
                """,
            ]))

        let metrics = [metric("Elapsed", "2.1s")]
        let stamped = state.stampTurnMetrics(metrics, turnId: "t1")
        #expect(stamped)
        #expect(state.rows.last?.turnMetrics == metrics)
        #expect(TurnBuilder.turns(from: state.rows, activeTurnId: nil).first?.turnMetrics == metrics)
    }

    @Test func turnCompletedEventDecodesMetrics() throws {
        let json = """
        {"type":"turn_completed","provider":"claude","turnId":"t1",
         "metrics":[{"label":"Model","value":"opus"},{"label":"Cache","value":"75%","tone":"ok"}]}
        """
        let event = try JSONDecoder().decode(
            AgentStreamEvent.self, from: Data(json.utf8))
        guard case .turnCompleted(let turnId, _, let metrics) = event else {
            Issue.record("expected .turnCompleted, got \(event)")
            return
        }
        #expect(turnId == "t1")
        let decoded = try #require(metrics)
        #expect(decoded.map(\.label) == ["Model", "Cache"])
        #expect(decoded.last?.tone == AgentMetricTone.ok)
    }

    @Test func unknownToneDoesNotBreakTheEvent() throws {
        let json = """
        {"type":"turn_completed","provider":"claude","turnId":"t1",
         "metrics":[{"label":"Cache","value":"75%","tone":"sparkly"}]}
        """
        let event = try JSONDecoder().decode(
            AgentStreamEvent.self, from: Data(json.utf8))
        guard case .turnCompleted(_, _, let metrics) = event else {
            Issue.record("expected .turnCompleted, got \(event)")
            return
        }
        let decoded = try #require(metrics)
        #expect(decoded.first?.tone == AgentMetricTone.unknown("sparkly"))
    }

    private func makePage(
        entryJSONs: [String], epoch: String = "e", nextSeq: Int = 5
    ) throws -> FetchAgentTimelineRequest.Response {
        let json = """
        {"requestId":"r","agentId":"a","direction":"tail","epoch":"\(epoch)","reset":false,"staleCursor":false,"gap":false,"window":{"minSeq":0,"maxSeq":\(nextSeq - 1),"nextSeq":\(nextSeq)},"hasOlder":false,"hasNewer":false,"entries":[\(entryJSONs.joined(separator: ","))]}
        """
        return try JSONDecoder().decode(
            FetchAgentTimelineRequest.Response.self, from: Data(json.utf8))
    }
}
