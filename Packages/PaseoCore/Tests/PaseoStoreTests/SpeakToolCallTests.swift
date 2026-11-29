import Foundation
import Testing
@testable import PaseoProtocol
@testable import PaseoStore

/// A `speak` tool call read as the words the agent said (upstream `app/src/agent-stream/view.tsx`
/// speak branch; `tool-calls/detail-level/grouping.ts` leaves `speak` out of tool groups).
@Suite struct SpeakToolCallTests {
    @Test func unknownDetailWithStringInputIsSpoken() throws {
        let call = try decodeToolCall("""
        {"type":"tool_call","callId":"c1","name":"speak","status":"completed","error":null,
         "detail":{"type":"unknown","input":"The build passed.","output":null}}
        """)
        #expect(call.spokenText == "The build passed.")
    }

    @Test func nonStringOrBlankInputIsNotSpoken() throws {
        let objectInput = try decodeToolCall("""
        {"type":"tool_call","callId":"c1","name":"speak","status":"completed","error":null,
         "detail":{"type":"unknown","input":{"text":"hi"}}}
        """)
        #expect(objectInput.spokenText == nil)

        let blank = try decodeToolCall("""
        {"type":"tool_call","callId":"c2","name":"speak","status":"completed","error":null,
         "detail":{"type":"unknown","input":"   "}}
        """)
        #expect(blank.spokenText == nil)
    }

    @Test func otherNamesAndDetailTypesAreNotSpoken() throws {
        let bash = try decodeToolCall("""
        {"type":"tool_call","callId":"c1","name":"Bash","status":"completed","error":null,
         "detail":{"type":"shell","command":"ls"}}
        """)
        #expect(bash.spokenText == nil)

        let normalizedSpeak = try decodeToolCall("""
        {"type":"tool_call","callId":"c2","name":"speak","status":"completed","error":null,
         "detail":{"type":"plain_text","text":"hi"}}
        """)
        #expect(normalizedSpeak.spokenText == nil)
    }

    /// The spoken message is its own notice, not part of the work group on either side, so it
    /// keeps its place in the reading order and the groups stay separate.
    @Test func speakSplitsWorkGroupsIntoItsOwnNotice() throws {
        let speak = try decodeToolCall("""
        {"type":"tool_call","callId":"c1","name":"speak","status":"completed","error":null,
         "detail":{"type":"unknown","input":"hello"}}
        """)
        let rows = [
            row(1, .reasoning(.init(text: "think"))),
            row(2, .toolCall(speak)),
            row(3, .toolCall(ToolCall(
                callId: "c2", name: "Bash", status: .completed,
                detail: .shell(command: "ls", cwd: nil, output: nil, exitCode: nil), error: nil))),
        ]
        let segments = TurnBuilder.turns(from: rows, activeTurnId: nil).first?.segments ?? []
        #expect(segments.map(\.id) == ["work:seq:1", "seq:2", "work:seq:3"])
        guard segments.count == 3, case .notice(let notice) = segments[1],
              case .toolCall(let call) = notice.item
        else {
            Issue.record("the speak call should be its own notice"); return
        }
        #expect(call.spokenText == "hello")
    }

    private func decodeToolCall(_ json: String) throws -> ToolCall {
        let data = try #require(json.data(using: .utf8))
        return try JSONDecoder().decode(ToolCall.self, from: data)
    }

    private func row(_ seq: Int, _ item: TimelineItem) -> TimelineRow {
        TimelineRow(
            id: "seq:\(seq)", turnId: "t1", item: item,
            timestamp: "2026-11-08T21:00:0\(seq).000Z", seqStart: seq, seqEnd: seq)
    }
}
