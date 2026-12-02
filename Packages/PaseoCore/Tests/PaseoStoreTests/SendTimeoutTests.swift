import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// Sending to an agent that is slow to start (Codex) waits long enough for the host's 120 s
/// run-start wait to answer, instead of timing out at the default 30 s. Upstream
/// `SEND_AGENT_MESSAGE_TIMEOUT_MS` (753947a118).
@Suite(.timeLimit(.minutes(2))) @MainActor
struct SendTimeoutTests {
    private nonisolated static func accepted(
        _ request: SendAgentMessageRequest
    ) throws -> SendAgentMessageRequest.Response {
        try JSONDecoder().decode(
            SendAgentMessageRequest.Response.self,
            from: Data(
                #"{"requestId":"\#(request.requestId)","agentId":"\#(request.agentId)","accepted":true}"#
                    .utf8))
    }

    @Test func plainSendWaitsTheRunStartBudget() async {
        let client = FakeDaemonClient()
        client.onSendMessage { request in try Self.accepted(request) }
        let store = ConversationStore(agentId: "a", client: client)

        await store.send("hello")

        #expect(client.timeouts(SendAgentMessageRequest.self) == [.seconds(150)])
    }

    @Test func attachmentSendWaitsTheRunStartBudget() async {
        let client = FakeDaemonClient()
        client.onSendMessage { request in try Self.accepted(request) }
        let store = ConversationStore(agentId: "a", client: client)

        _ = await store.sendWithAttachments("hello")

        #expect(client.timeouts(SendAgentMessageRequest.self) == [.seconds(150)])
    }

    /// The longer wait is scoped to the send: every other request keeps the 30 s default.
    @Test func otherRequestsKeepTheDefaultTimeout() async {
        let client = FakeDaemonClient()
        client.onCancel { request in
            try JSONDecoder().decode(
                CancelAgentRequest.Response.self,
                from: Data(
                    #"{"requestId":"\#(request.requestId)","agentId":"\#(request.agentId)"}"#
                        .utf8))
        }
        let store = ConversationStore(agentId: "a", client: client)

        await store.cancel()

        #expect(client.timeouts(CancelAgentRequest.self) == [.seconds(30)])
    }

    /// A send whose answer never arrives stays outcome-unknown (the message may have landed),
    /// instead of being rolled back as a clean failure.
    @Test func timedOutSendStaysOutcomeUnknown() async {
        let client = FakeDaemonClient()
        client.onSendMessage { _ in throw ConnectionError.timeout }
        let store = ConversationStore(agentId: "a", client: client)

        await store.send("hello")

        #expect(store.sendOutcomeUnknown)
        #expect(store.actionError != nil)
        #expect(client.timeouts(SendAgentMessageRequest.self) == [.seconds(150)])
    }
}
