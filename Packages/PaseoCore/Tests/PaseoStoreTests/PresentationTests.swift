import Foundation
import Testing
@testable import PaseoProtocol
@testable import PaseoStore

@Suite struct PresentationTests {
    @Test func fixtureToolCallsReadWell() throws {
        let calls = try Load.page().entries.compactMap { entry -> ToolCall? in
            if case .toolCall(let call) = entry.item { call } else { nil }
        }
        let rows = calls.map { ToolCallPresentation($0) }
        let shell = try #require(rows.first { $0.title == "Shell" })
        #expect(shell.subtitle == "ls -la")
        #expect(rows.contains { $0.title == "Read" && $0.subtitle == "convert.py" })
        #expect(rows.contains { $0.title == "Edit" && $0.subtitle == "convert.py" })
        #expect(rows.contains { $0.title == "Search" && $0.subtitle == "weather" })
        #expect(rows.allSatisfy { $0.status == .succeeded })
    }

    @Test func humanizesToolNames() {
        #expect(ToolCallPresentation.humanize("mcp__paseo__list_agents") == "List agents")
        #expect(ToolCallPresentation.humanize("Bash") == "Bash")
    }

    @Test func workSummary() {
        let thought = TimelineRow(id: "seq:1", turnId: "t", item: .reasoning(.init(text: "a")), timestamp: "", seqStart: 1, seqEnd: 1)
        #expect(Turn.WorkGroup(rows: [thought, thought]).summary == "2 thoughts")
    }

    // MARK: - Plan outcome (`app/src/tool-calls/presentation.ts:89-95`)

    private func planCall(_ status: ToolCall.Status, approved: Bool? = nil) -> ToolCall {
        let metadata = approved.map { JSONValue.object(["approved": .bool($0)]) }
        return ToolCall(
            callId: "p", name: "ExitPlanMode", status: status,
            detail: .plan(text: "1. Do the thing"), error: nil, metadata: metadata)
    }

    @Test func runningPlanIsPending() {
        let call = planCall(.running)
        #expect(call.planOutcome == .pending)
        #expect(ToolCallPresentation(call).planOutcome == .pending)
    }

    @Test func completedPlanCarriesTheDaemonsApproval() {
        #expect(planCall(.completed, approved: true).planOutcome == .approved)
        // The daemon rewrites a rejection to completed with `approved: false`.
        #expect(planCall(.completed, approved: false).planOutcome == .rejected)
        #expect(planCall(.completed).planOutcome == nil)
    }

    @Test func canceledPlanWinsOverAStaleApproval() {
        #expect(planCall(.canceled, approved: true).planOutcome == .canceled)
    }

    @Test func presentationOnlyReportsOutcomesForPlanDetails() {
        let call = ToolCall(
            callId: "b", name: "Bash", status: .running,
            detail: .shell(command: "ls", cwd: nil, output: nil, exitCode: nil), error: nil)
        // The raw resolver reads only status and metadata; a running call is pending.
        #expect(call.planOutcome == .pending)
        // A running shell is not a plan: the presentation only reads it for a plan detail.
        #expect(ToolCallPresentation(call).planOutcome == nil)
    }

    /// The `approved` flag must decode from the wire key `metadata`, not just be injected.
    @Test func metadataApprovedDecodesFromTheWire() throws {
        let json = #"""
        {"type":"tool_call","callId":"p","name":"ExitPlanMode","status":"completed",
         "detail":{"type":"plan","text":"1. Do the thing"},"metadata":{"approved":false}}
        """#
        let item = try JSONDecoder().decode(TimelineItem.self, from: Data(json.utf8))
        guard case .toolCall(let call) = item else {
            Issue.record("expected a tool call, got \(item)")
            return
        }
        #expect(call.planOutcome == .rejected)
        #expect(ToolCallPresentation(call).planOutcome == .rejected)
    }
}
