#if canImport(UIKit)
import Foundation
import PaseoKit
import PaseoProtocol
import PaseoStore
import Testing

@testable import PaseoUI

/// Which queue a long-press uses: the host's when it advertises `features.agentMessageQueue`,
/// the client-only one otherwise (upstream 6fffbb8c18; lane gating on daemon 0.18.2).
@Suite @MainActor
struct ChatQueueModeTests {
    private final class RequestBox: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: SendAgentMessageRequest?
        func record(_ request: SendAgentMessageRequest) {
            lock.lock()
            stored = request
            lock.unlock()
        }
        var request: SendAgentMessageRequest? {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
    }

    private func serverInfo(_ supported: Bool) throws -> ServerInfo {
        try JSONDecoder().decode(
            ServerInfo.self,
            from: Data(
                #"{"serverId":"host","features":{"agentMessageQueue":\#(supported)}}"#.utf8))
    }

    @Test func aSupportingHostQueuesThroughTheHost() async throws {
        let box = RequestBox()
        let client = SyntheticDaemonClient(page: try SyntheticHistory.page(turns: 0))
        client.onSendAgentMessage = { request in
            box.record(request)
            return SendAgentMessageRequest.Response(
                agentId: request.agentId, accepted: true, messageId: "q1",
                deliveryStatus: "queued")
        }
        let session = HostSession(client: client)
        session.agentQueue.serverInfoChanged(try serverInfo(true))
        let store = session.conversation(for: SyntheticHistory.agentId)
        let controller = ChatController(session: session, store: store)
        store.draft = "hold this"

        controller.queueDraft(attachments: [])

        var waited = 0
        while box.request == nil, waited < 200 {
            try await Task.sleep(for: .milliseconds(5))
            waited += 1
        }
        let request = try #require(box.request)
        #expect(request.activeTurnBehavior == "queue")
        #expect(request.text == "hold this")
        #expect(controller.supportsHostQueue)
        #expect(
            controller.composerQueue.queue(for: store.agentId).isEmpty,
            "the local queue must not be used on a supporting host")
    }

    @Test func anOldHostStillQueuesLocally() async throws {
        let box = RequestBox()
        let client = SyntheticDaemonClient(page: try SyntheticHistory.page(turns: 0))
        client.onSendAgentMessage = { request in
            box.record(request)
            return SendAgentMessageRequest.Response(agentId: request.agentId, accepted: true)
        }
        let session = HostSession(client: client)
        session.agentQueue.serverInfoChanged(try serverInfo(false))
        let store = session.conversation(for: "old-host-agent")
        let controller = ChatController(session: session, store: store)
        store.draft = "still local"

        controller.queueDraft(attachments: [])

        #expect(!controller.supportsHostQueue)
        #expect(box.request == nil, "an old host is never asked to queue")
        #expect(
            controller.composerQueue.queue(for: store.agentId).messages.map(\.text) == ["still local"])
        // The local queue still sends on its idle edge, as it did before the host queue existed.
        controller.flushQueuedMessage()
        var waited = 0
        while box.request == nil, waited < 200 {
            try await Task.sleep(for: .milliseconds(5))
            waited += 1
        }
        let flush = try #require(box.request)
        #expect(flush.activeTurnBehavior == "steer")
        // Leave the shared store as this test found it.
        controller.composerQueue.mutate(store.agentId) { queue in
            for message in queue.messages { _ = queue.take(message.id) }
        }
    }
}
#endif
