import Foundation
import PaseoProtocol
import Testing

@testable import PaseoStore

/// Provider switch markers in the transcript (upstream 5f453a2f74): a history page and a live
/// append both keep the marker in order, the pending marker is upgraded in place, turn building
/// treats it as a non-message notice, and find never resolves to it.
@Suite struct ProviderSwitchTimelineTests {
    private func page(entries: String, nextSeq: Int) throws -> FetchAgentTimelineRequest.Response {
        let json = """
        {
          "requestId": "r", "agentId": "agent-1", "direction": "tail", "epoch": "epoch-1",
          "reset": true, "staleCursor": false, "gap": false,
          "window": {"minSeq": 1, "maxSeq": \(nextSeq - 1), "nextSeq": \(nextSeq)},
          "hasOlder": false, "hasNewer": false, "entries": [\(entries)]
        }
        """
        return try JSONDecoder().decode(
            FetchAgentTimelineRequest.Response.self, from: Data(json.utf8))
    }

    private func stream(seq: Int, item: String, turnId: String) throws -> AgentStreamPayload {
        let json = """
        {
          "agentId": "agent-1", "timestamp": "2026-12-01T00:01:00.000Z",
          "seq": \(seq), "epoch": "epoch-1",
          "event": {"type": "timeline", "turnId": "\(turnId)", "item": \(item)}
        }
        """
        return try JSONDecoder().decode(AgentStreamPayload.self, from: Data(json.utf8))
    }

    private let switchItem = """
    {"type":"provider_switch","fromProvider":"claude","toProvider":"codex",
     "fromModel":"claude-opus-4","toModel":"gpt-5",
     "context":{"includedItems":12,"truncated":true,"charCount":3400,
                "budgetChars":8000,"omittedReasons":["char_budget"]}}
    """

    @Test func aHistoryPageKeepsTheMarkerInOrder() throws {
        let entries = """
        {"provider":"claude","item":{"type":"user_message","text":"hi"},"turnId":"t1",
         "timestamp":"2026-12-01T00:00:00.000Z","seqStart":1,"seqEnd":1},
        {"provider":"codex","item":\(switchItem),"turnId":"t2",
         "timestamp":"2026-12-01T00:00:01.000Z","seqStart":2,"seqEnd":2},
        {"provider":"codex","item":{"type":"assistant_message","text":"hello again"},"turnId":"t2",
         "timestamp":"2026-12-01T00:00:02.000Z","seqStart":3,"seqEnd":3}
        """
        var state = TimelineState()
        state.applyPage(try page(entries: entries, nextSeq: 4))

        #expect(state.rows.map(\.seqStart) == [1, 2, 3])
        guard case .providerSwitch(let marker) = state.rows[1].item else {
            Issue.record("expected the marker row")
            return
        }
        #expect(marker.fromProvider == "claude")
        #expect(marker.toProvider == "codex")
        #expect(state.rows[1].id == "seq:2")

        // The marker is a notice segment, not a user/prose message.
        let turns = TurnBuilder.turns(from: state.rows, activeTurnId: nil)
        #expect(turns.count == 2)
        guard case .notice(let markerRow)? = turns[1].segments.first else {
            Issue.record("expected the marker as the second turn's first notice")
            return
        }
        if case .providerSwitch = markerRow.item {} else {
            Issue.record("notice row is not the provider switch")
        }
        #expect(turns[1].userMessage == nil)
    }

    @Test func aLiveAppendKeepsTheMarkerInOrder() throws {
        let entries = """
        {"provider":"claude","item":{"type":"user_message","text":"hi"},"turnId":"t1",
         "timestamp":"2026-12-01T00:00:00.000Z","seqStart":1,"seqEnd":1},
        {"provider":"claude","item":{"type":"assistant_message","text":"done"},"turnId":"t1",
         "timestamp":"2026-12-01T00:00:01.000Z","seqStart":2,"seqEnd":2}
        """
        var state = TimelineState()
        state.applyPage(try page(entries: entries, nextSeq: 3))
        let markerPayload = try stream(seq: 3, item: switchItem, turnId: "t2")
        #expect(state.applyStream(markerPayload) == .applied)

        #expect(state.rows.map(\.seqStart) == [1, 2, 3])
        guard case .providerSwitch? = state.rows.last?.item else {
            Issue.record("expected the live marker at the tail")
            return
        }
        let turns = TurnBuilder.turns(from: state.rows, activeTurnId: nil)
        guard case .notice(let markerRow)? = turns.last?.segments.last else {
            Issue.record("expected the marker as the last notice")
            return
        }
        if case .providerSwitch = markerRow.item {} else {
            Issue.record("notice row is not the provider switch")
        }
    }

    @Test func aPendingMarkerIsUpgradedInPlaceAndRolledBackWithTheBubble() throws {
        var state = TimelineState()
        state.applyPage(try page(entries: "", nextSeq: 1))
        state.addPendingProviderSwitch(
            fromProvider: "claude", toProvider: "codex",
            fromModel: "claude-opus-4", toModel: "gpt-5",
            clientMessageId: "msg-1", timestamp: "2026-12-01T00:00:00.000Z")
        state.addPendingUserMessage(
            text: "continue", clientMessageId: "msg-1",
            timestamp: "2026-12-01T00:00:00.000Z")
        #expect(state.rows.count == 2)
        #expect(state.rows[0].id == "switch:msg-1")
        #expect(state.rows[0].isPending)
        #expect(state.rows[1].id == "local:msg-1")

        let committed = try stream(seq: 1, item: switchItem, turnId: "t2")
        #expect(state.applyStream(committed) == .applied)
        #expect(state.rows.count == 2, "the committed marker replaces the pending one in place")
        #expect(state.rows[0].id == "switch:msg-1", "the mounted row keeps its identity")
        #expect(!state.rows[0].isPending)
        #expect(state.rows[0].seqStart == 1)

        // A rollback removes both optimistic rows, never the committed marker.
        state.addPendingProviderSwitch(
            fromProvider: "codex", toProvider: "pi", fromModel: nil, toModel: nil,
            clientMessageId: "msg-2", timestamp: "2026-12-01T00:00:01.000Z")
        state.addPendingUserMessage(
            text: "again", clientMessageId: "msg-2", timestamp: "2026-12-01T00:00:01.000Z")
        state.removePendingProviderSwitch(clientMessageId: "msg-2")
        state.removePendingUserMessage(clientMessageId: "msg-2")
        #expect(state.rows.count == 2)
        guard case .providerSwitch = state.rows[0].item else {
            Issue.record("the committed marker must survive a rollback")
            return
        }
    }

    @Test func aHistoryPageConfirmsThePendingMarkerInPlace() throws {
        var state = TimelineState()
        state.applyPage(try page(entries: "", nextSeq: 1))
        state.addPendingProviderSwitch(
            fromProvider: "claude", toProvider: "codex", fromModel: nil, toModel: nil,
            clientMessageId: "msg-3", timestamp: "2026-12-01T00:00:00.000Z")
        state.addPendingUserMessage(
            text: "continue", clientMessageId: "msg-3",
            timestamp: "2026-12-01T00:00:00.000Z")

        let entries = """
        {"provider":"codex","item":\(switchItem),"turnId":"t2",
         "timestamp":"2026-12-01T00:00:01.000Z","seqStart":1,"seqEnd":1},
        {"provider":"codex","item":{"type":"user_message","text":"continue","clientMessageId":"msg-3"},
         "turnId":"t2","timestamp":"2026-12-01T00:00:02.000Z","seqStart":2,"seqEnd":2}
        """
        state.applyPage(try page(entries: entries, nextSeq: 3))

        #expect(state.rows.count == 2, "the page rows replace both optimistic rows")
        #expect(state.rows[0].id == "switch:msg-3", "the marker keeps its mounted identity")
        #expect(!state.rows.contains(where: { $0.isPending }))
        guard case .providerSwitch? = state.rows.first?.item else {
            Issue.record("expected the committed marker")
            return
        }
    }

    @Test func findNeverResolvesToTheMarker() throws {
        let entries = """
        {"provider":"claude","item":{"type":"user_message","text":"hi"},"turnId":"t1",
         "timestamp":"2026-12-01T00:00:00.000Z","seqStart":1,"seqEnd":1},
        {"provider":"codex","item":\(switchItem),"turnId":"t2",
         "timestamp":"2026-12-01T00:00:01.000Z","seqStart":2,"seqEnd":2}
        """
        var state = TimelineState()
        state.applyPage(try page(entries: entries, nextSeq: 3))
        let turns = TurnBuilder.turns(from: state.rows, activeTurnId: nil)
        #expect(FindNavigation.target(in: turns, seq: 2, role: .user) == nil)
        #expect(FindNavigation.target(in: turns, seq: 2, role: .assistant) == nil)
        #expect(FindNavigation.target(in: turns, seq: 1, role: .user)?.rowSeqEnd == 1)
    }
}
