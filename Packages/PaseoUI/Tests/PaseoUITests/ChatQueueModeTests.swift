#if canImport(UIKit)
import Foundation
import PaseoKit
import PaseoProtocol
import PaseoStore
import Testing

@testable import PaseoUI

/// Which queue a long-press uses: the host's when it advertises `features.agentMessageQueue`,
/// the client-only one otherwise (upstream 6fffbb8c18; lane gating on daemon 0.18.2). Also covers
/// the host queue's Edit, Send now and Remove paths.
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

    private struct Refused: LocalizedError {
        var errorDescription: String? { "host refused" }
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

    // MARK: Host queue commands

    @Test func aSupportingHostNeverFlushesAStaleLocalQueue() async throws {
        let client = SyntheticDaemonClient(page: try SyntheticHistory.page(turns: 0))
        client.onSendAgentMessage = { request in
            SendAgentMessageRequest.Response(agentId: request.agentId, accepted: true)
        }
        let (_, store, controller) = try await makeController(
            client: client, supported: true)
        controller.composerQueue = ComposerQueueStore(fileURL: nil)
        controller.composerQueue.mutate(store.agentId) { _ = $0.enqueue("stale local row") }

        controller.flushQueuedMessage()
        try await Task.sleep(for: .milliseconds(100))

        #expect(
            client.requests(SendAgentMessageRequest.self).isEmpty,
            "a supporting host must not send a stale local row")
        #expect(
            controller.composerQueue.queue(for: store.agentId).messages.map(\.text)
                == ["stale local row"],
            "the stale row is left untouched, not silently dropped")
    }

    @Test func editingAHostRowRestoresItsTextAndUploadedFile() async throws {
        let file = AgentAttachment.uploadedFile(
            .init(
                id: "f1", fileName: "notes.pdf", mimeType: "application/pdf", size: 42,
                path: "/daemon/uploads/f1"))
        let message = queuedMessage(
            id: "m1", seq: 1, text: "edit me", attachments: [file])
        let client = SyntheticDaemonClient(
            page: try SyntheticHistory.page(turns: 0),
            agentQueue: queueResponse([message]))
        client.onAgentQueueWithdraw = { request in
            AgentQueueWithdrawRequest.Response(
                requestId: request.requestId, agentId: request.agentId,
                messageId: request.messageId, withdrawn: true, item: message)
        }
        let (session, store, controller) = try await makeController(
            client: client, supported: true)
        let queuedMessages = await waitForQueue(session)
        let queued = try #require(queuedMessages.first)

        let edited = await controller.editHostQueuedMessage(queued)

        #expect(edited)
        #expect(store.draft == "edit me")
        #expect(
            controller.attachmentStore.items(for: store.agentId).contains { item in
                if case .done(let uploaded) = item.phase { return uploaded.id == "f1" }
                return false
            },
            "the withdrawn row's uploaded file comes back as a tray reference")
        #expect(session.agentQueue.queue(for: store.agentId).items.isEmpty)
        controller.attachmentStore.clearAll(for: store.agentId, store: store)
    }

    @Test func sendingAHostRowNowMapsTheSendBehavior() async throws {
        let messages = [
            queuedMessage(id: "m1", seq: 1, text: "steer me"),
            queuedMessage(id: "m2", seq: 2, text: "queue me"),
        ]
        let client = SyntheticDaemonClient(
            page: try SyntheticHistory.page(turns: 0),
            agentQueue: queueResponse(messages))
        client.onAgentQueuePromote = { request in
            AgentQueuePromoteRequest.Response(
                requestId: request.requestId, agentId: request.agentId,
                messageId: request.messageId, promoted: true)
        }
        let (session, _, controller) = try await makeController(
            client: client, supported: true)
        let queued = await waitForQueue(session)

        await controller.sendHostQueuedNow(queued[0], behavior: "steer")
        await controller.sendHostQueuedNow(queued[1], behavior: "queue")

        #expect(
            client.requests(AgentQueuePromoteRequest.self).map(\.activeTurnBehavior)
                == ["steer", "interrupt"],
            "only steer steers; queue and interrupt both interrupt")
    }

    @Test func removingAHostRowReportsTheHostsAnswer() async throws {
        let messages = [
            queuedMessage(id: "m1", seq: 1, text: "remove me"),
            queuedMessage(id: "m2", seq: 2, text: "gone already"),
            queuedMessage(id: "m3", seq: 3, text: "dispatching"),
            queuedMessage(id: "m4", seq: 4, text: "host fails"),
        ]
        let client = SyntheticDaemonClient(
            page: try SyntheticHistory.page(turns: 0),
            agentQueue: queueResponse(messages))
        client.onAgentQueueWithdraw = { request in
            switch request.messageId {
            case "m1":
                return AgentQueueWithdrawRequest.Response(
                    requestId: request.requestId, agentId: request.agentId,
                    messageId: request.messageId, withdrawn: true)
            case "m2":
                return AgentQueueWithdrawRequest.Response(
                    requestId: request.requestId, agentId: request.agentId,
                    messageId: request.messageId, withdrawn: false, reason: "not_found")
            case "m3":
                return AgentQueueWithdrawRequest.Response(
                    requestId: request.requestId, agentId: request.agentId,
                    messageId: request.messageId, withdrawn: false,
                    reason: "already_dispatching")
            default:
                throw Refused()
            }
        }
        let (session, _, controller) = try await makeController(
            client: client, supported: true)
        let toast = ToastCenter()
        controller.toastCenter = toast
        let queued = await waitForQueue(session)
        func row(_ id: String) -> QueuedAgentMessage {
            queued.first { $0.id == id } ?? queuedMessage(id: id, seq: 9, text: "")
        }

        // A confirmed removal hides the row and says nothing.
        await controller.removeHostQueuedMessage(row("m1"))
        #expect(toast.current == nil)
        #expect(
            !session.agentQueue.queue(for: SyntheticHistory.agentId).items
                .contains { $0.id == "m1" })

        // Another client already removed it: no row, nothing to report.
        await controller.removeHostQueuedMessage(row("m2"))
        #expect(toast.current == nil)

        // The host is sending it; the reader learns why the row stays.
        await controller.removeHostQueuedMessage(row("m3"))
        #expect(toast.current?.message == "Message is already sending")

        // A failed request shows the host's error.
        await controller.removeHostQueuedMessage(row("m4"))
        #expect(toast.current?.message == "host refused")
    }

    @Test func editingAHostRowThatIsAlreadySendingSaysSo() async throws {
        let message = queuedMessage(id: "m1", seq: 1, text: "busy")
        let client = SyntheticDaemonClient(
            page: try SyntheticHistory.page(turns: 0),
            agentQueue: queueResponse([message]))
        client.onAgentQueueWithdraw = { request in
            AgentQueueWithdrawRequest.Response(
                requestId: request.requestId, agentId: request.agentId,
                messageId: request.messageId, withdrawn: false,
                reason: "already_dispatching")
        }
        let (session, _, controller) = try await makeController(
            client: client, supported: true)
        let toast = ToastCenter()
        controller.toastCenter = toast
        let queued = await waitForQueue(session)

        let edited = await controller.editHostQueuedMessage(queued[0])

        #expect(!edited)
        #expect(toast.current?.message == "Message is already sending")
    }

    // MARK: Host queue helpers

    private func makeController(
        client: SyntheticDaemonClient, supported: Bool
    ) async throws -> (HostSession, ConversationStore, ChatController) {
        let session = HostSession(client: client)
        session.agentQueue.serverInfoChanged(try serverInfo(supported))
        let store = session.conversation(for: SyntheticHistory.agentId)
        if supported {
            await session.agentQueue.activate(agentId: store.agentId)
        }
        return (session, store, ChatController(session: session, store: store))
    }

    private func waitForQueue(_ session: HostSession) async -> [QueuedAgentMessage] {
        for _ in 0..<200 {
            let items = session.agentQueue.queue(for: SyntheticHistory.agentId).items
            if !items.isEmpty { return items }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return session.agentQueue.queue(for: SyntheticHistory.agentId).items
    }

    private func queuedMessage(
        id: String, seq: Int, text: String, attachments: [AgentAttachment]? = nil
    ) -> QueuedAgentMessage {
        QueuedAgentMessage(
            id: id, seq: seq, enqueuedAt: "", text: text, attachments: attachments,
            sender: .user, held: false, state: .queued)
    }

    private func queueResponse(
        _ messages: [QueuedAgentMessage]
    ) -> AgentQueueSyncRequest.Response {
        AgentQueueSyncRequest.Response(
            requestId: "sync", subscriptionId: "sub-1",
            sync: AgentQueueSyncMeta(
                mode: "snapshot", epoch: "e1", headSeq: messages.map(\.seq).max() ?? 0),
            snapshot: AgentQueueSnapshot(
                items: messages.map { AgentQueueVersionedItem(seq: $0.seq, value: $0) },
                meta: AgentQueueMeta(held: false)))
    }
}
#endif
