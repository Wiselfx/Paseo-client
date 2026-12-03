import Foundation
import PaseoProtocol
import Testing

/// The host's durable message queue wire (upstream 6fffbb8c18). Fixtures mirror
/// `packages/protocol/src/messages.agent-queue.test.ts`.
@Suite
struct AgentQueueProtocolTests {
    private let decoder = JSONDecoder()

    private func payload<T: Decodable & Sendable>(_ json: String, as type: T.Type) throws -> T {
        try decoder.decode(SessionPayloadEnvelope<T>.self, from: Data(json.utf8)).payload
    }

    private func messageJSON<R: PaseoRequest>(_ request: R) throws -> [String: Any] {
        let data = try JSONEncoder().encode(SessionRequestEnvelope(request))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(root["message"] as? [String: Any])
    }

    private let userItem = """
        {"id":"msg-1","seq":1,"enqueuedAt":"2026-11-30T08:00:00.000Z",
         "text":"Follow up on the build","sender":{"kind":"user"},
         "held":false,"state":"queued"}
        """

    private let agentItem = """
        {"id":"msg-2","seq":2,"enqueuedAt":"2026-11-30T08:00:01.000Z",
         "text":"Worker finished",
         "attachments":[{"type":"uploaded_file","id":"up-1","fileName":"shot.png",
           "mimeType":"image/png","size":123,"path":"/tmp/uploads/up-1/shot.png","role":"image"}],
         "sender":{"kind":"agent_message","agentId":"agent-worker","serverId":"server-1",
           "title":"Worker"},
         "held":true,"state":"dispatching",
         "providerSwitch":{"provider":"claude","model":"opus","modeId":"full"}}
        """

    // MARK: Senders and rows

    @Test func decodesEverySenderVariant() throws {
        func sender(_ json: String) throws -> QueuedMessageSender {
            try decoder.decode(QueuedMessageSender.self, from: Data(json.utf8))
        }

        let user = try sender(#"{"kind":"user"}"#)
        #expect(user == .user)
        let message = try sender(
            #"{"kind":"agent_message","agentId":"agent-1","serverId":"srv-1","title":"Worker"}"#)
        #expect(message == .agentMessage(agentId: "agent-1", serverId: "srv-1", title: "Worker"))
        let notification = try sender(
            #"{"kind":"agent_notification","agentId":"agent-2","event":"finished"}"#)
        #expect(
            notification
                == .agentNotification(agentId: "agent-2", serverId: nil, title: nil, event: "finished"))
        let changeRequest = try sender(
            #"{"kind":"change_request_update","url":"https://github.com/org/repo/pull/42"}"#)
        #expect(
            changeRequest
                == .changeRequestUpdate(url: "https://github.com/org/repo/pull/42"))
        let future = try sender(#"{"kind":"future_sender","x":1}"#)
        #expect(future == .unknown(kind: "future_sender"))
    }

    @Test func decodesARowWithAttachmentsAndProviderSwitch() throws {
        let item = try decoder.decode(QueuedAgentMessage.self, from: Data(agentItem.utf8))
        #expect(item.id == "msg-2")
        #expect(item.seq == 2)
        #expect(item.text == "Worker finished")
        #expect(item.held)
        #expect(item.state == .dispatching)
        #expect(item.attachments?.count == 1)
        #expect(item.sender == .agentMessage(agentId: "agent-worker", serverId: "server-1", title: "Worker"))
        #expect(item.providerSwitch?.provider == "claude")
        #expect(item.providerSwitch?.model == "opus")
        #expect(item.providerSwitch?.modeId == "full")
    }

    // MARK: Sync responses

    @Test func decodesASnapshotResponse() throws {
        let response = try payload(
            """
            {"type":"session","message":{"type":"agent.queue.sync.response","payload":{
              "requestId":"req-sync","subscriptionId":"sub-1",
              "sync":{"mode":"snapshot","epoch":"epoch-1","headSeq":3,"reason":"no_cursor"},
              "snapshot":{"items":[{"seq":1,"value":\(userItem)},{"seq":3,"value":\(userItem)}],
                          "meta":{"held":false}},
              "error":null}}}
            """, as: AgentQueueSyncRequest.Response.self)
        #expect(response.requestId == "req-sync")
        #expect(response.subscriptionId == "sub-1")
        #expect(response.sync?.mode == "snapshot")
        #expect(response.sync?.headSeq == 3)
        #expect(response.snapshot?.items.count == 2)
        #expect(response.snapshot?.meta?.held == false)
        #expect(response.error == nil)
    }

    @Test func decodesAChangesResponseWithRemovals() throws {
        let response = try payload(
            """
            {"type":"session","message":{"type":"agent.queue.sync.response","payload":{
              "requestId":"req-changes","subscriptionId":"sub-1",
              "sync":{"mode":"changes","epoch":"epoch-1","headSeq":5},
              "delta":{"upserts":[],"removals":[{"id":"msg-1","seq":5}],"meta":{"held":true}},
              "error":null}}}
            """, as: AgentQueueSyncRequest.Response.self)
        #expect(response.sync?.mode == "changes")
        #expect(response.delta?.removals == [AgentQueueRemoval(id: "msg-1", seq: 5)])
        #expect(response.delta?.meta?.held == true)
    }

    // MARK: Commands

    @Test func decodesWithdrawResponsesAndMissReasons() throws {
        let success = try payload(
            """
            {"type":"session","message":{"type":"agent.queue.withdraw.response","payload":{
              "requestId":"req-w","agentId":"agent-1","messageId":"msg-1",
              "withdrawn":true,"item":\(userItem),"reason":null,"error":null}}}
            """, as: AgentQueueWithdrawRequest.Response.self)
        #expect(success.withdrawn)
        #expect(success.item?.id == "msg-1")

        for reason in ["not_found", "already_dispatching"] {
            let miss = try payload(
                """
                {"type":"session","message":{"type":"agent.queue.withdraw.response","payload":{
                  "requestId":"req-w","agentId":"agent-1","messageId":"msg-1",
                  "withdrawn":false,"item":null,"reason":"\(reason)","error":null}}}
                """, as: AgentQueueWithdrawRequest.Response.self)
            #expect(!miss.withdrawn)
            #expect(miss.item == nil)
            #expect(miss.reason == reason)
        }
    }

    @Test func decodesPromoteResponses() throws {
        let promoted = try payload(
            """
            {"type":"session","message":{"type":"agent.queue.promote.response","payload":{
              "requestId":"req-p","agentId":"agent-1","messageId":"msg-1",
              "promoted":true,"reason":null,"error":null}}}
            """, as: AgentQueuePromoteRequest.Response.self)
        #expect(promoted.promoted)

        let miss = try payload(
            """
            {"type":"session","message":{"type":"agent.queue.promote.response","payload":{
              "requestId":"req-p","agentId":"agent-1","messageId":"msg-1",
              "promoted":false,"reason":"already_dispatching","error":null}}}
            """, as: AgentQueuePromoteRequest.Response.self)
        #expect(!miss.promoted)
        #expect(miss.reason == "already_dispatching")
    }

    @Test func decodesAnUpdatePush() throws {
        let update = try payload(
            """
            {"type":"session","message":{"type":"agent.queue.update","payload":{
              "subscriptionId":"sub-1","epoch":"epoch-1","prevSeq":1,"seq":2,
              "event":{"upserts":[{"seq":2,"value":\(userItem)}],"removals":[],
                       "meta":{"held":true}}}}}
            """, as: AgentQueueUpdate.self)
        #expect(update.subscriptionId == "sub-1")
        #expect(update.prevSeq == 1)
        #expect(update.seq == 2)
        #expect(update.event.upserts.first?.value.id == "msg-1")
        #expect(update.event.meta?.held == true)
    }

    // MARK: Requests

    @Test func syncRequestNestsArgsAndSendsSubscribeAndCursor() throws {
        let message = try messageJSON(
            AgentQueueSyncRequest(
                agentId: "agent-1", subscribe: true,
                sync: AgentQueueCursor(epoch: "epoch-1", afterSeq: 2)))
        #expect(message["type"] as? String == "agent.queue.sync.request")
        let args = try #require(message["args"] as? [String: Any])
        #expect(args["agentId"] as? String == "agent-1")
        #expect(message["agentId"] == nil, "args are nested; a flat agentId is refused")
        let subscribe = message["subscribe"] as? [String: Any]
        #expect(subscribe != nil, "subscribe: {} opens the subscription")
        let sync = try #require(message["sync"] as? [String: Any])
        #expect(sync["epoch"] as? String == "epoch-1")
        #expect(sync["afterSeq"] as? Int == 2)
    }

    @Test func withdrawAndPromoteRequestsEncodeTheirFields() throws {
        let withdraw = try messageJSON(
            AgentQueueWithdrawRequest(agentId: "agent-1", messageId: "msg-1"))
        #expect(withdraw["type"] as? String == "agent.queue.withdraw.request")
        #expect(withdraw["agentId"] as? String == "agent-1")
        #expect(withdraw["messageId"] as? String == "msg-1")

        let promote = try messageJSON(
            AgentQueuePromoteRequest(
                agentId: "agent-1", messageId: "msg-1", activeTurnBehavior: "steer"))
        #expect(promote["type"] as? String == "agent.queue.promote.request")
        #expect(promote["activeTurnBehavior"] as? String == "steer")
    }

    @Test func sendResponseCarriesTheQueuedMessageId() throws {
        let response = try payload(
            """
            {"type":"session","message":{"type":"send_agent_message_response","payload":{
              "requestId":"req-1","agentId":"agent-1","accepted":true,
              "deliveryStatus":"queued","messageId":"msg-1","error":null}}}
            """, as: SendAgentMessageRequest.Response.self)
        #expect(response.accepted)
        #expect(response.messageId == "msg-1")
        #expect(response.deliveryStatus == "queued")
    }
}
