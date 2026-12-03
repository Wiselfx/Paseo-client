#if canImport(UIKit)
import Observation
import PaseoStore
import SwiftUI
import UIKit

extension ChatController {
    // MARK: Send

    var trimmedDraft: String {
        store.draft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// A send puts the reader back at the end and the transcript follows the reply as it streams.
    /// Upstream `agent-stream/bottom-anchor-controller.ts`: a `message-sent` request is
    /// `sticky-bottom` (`deriveModeForLocalRequest`), and a user scroll detaches it (`beginUserScroll`)
    /// until a gesture ends at the end (`endUserScroll`). The old top-anchored runway is not used.
    private func stickToEndForSend() {
        if anchoringToAnswer { anchoringToAnswer = false }
        if !isFollowing { isFollowing = true }
        sendEndRequest += 1
    }

    /// Called by the composer after it has checked `canSend`. Behaviour is the send button's
    /// (steer/queue/interrupt) choice.
    func send(behavior: String? = nil, attachments: [AgentAttachment]) {
        dictation.stop(keepingDraft: true)
        // A client slash command is never a message: run it instead of sending it.
        if runClientSlashCommandIfNeeded(attachments: attachments) { return }
        DraftStore.shared.markSent(DraftKey.agent(store.agentId))
        stickToEndForSend()
        Haptics.send()
        // Capture the text before the hop: the store clears the draft as it sends.
        let text = trimmedDraft
        // This device's images ride into the user bubble under the send's id: seed
        // memory now (the pending bubble renders before the network answers) and
        // persist thumbnails off main only if the daemon accepts the send. Another
        // device's bubbles — and evicted entries — have nothing and show nothing.
        let trayImages = attachmentStore.items(for: store.agentId).filter(\.isImage)
        // Capture the review scopes before the hop too: the user may remove the pill while the
        // request is in flight, and the sent review still has to clear its drafts.
        let reviewKeys = Set(
            attachmentStore.items(for: store.agentId).compactMap(\.reviewDraftKey))
        let sendId = UUID().uuidString
        UserImageCache.shared.seed(trayImages.compactMap(\.thumbnail), for: sendId)
        Task { [weak self] in
            guard let self else { return }
            let accepted = await self.store.sendWithAttachments(
                text, attachments: attachments, behavior: behavior, clientId: sendId)
            if accepted != nil {
                UserImageCache.shared.persist(trayImages.map(\.data), for: sendId)
                self.attachmentStore.consumeDoneAttachments(
                    for: self.store.agentId, sendingReviewKeys: reviewKeys)
            } else {
                // Refused or failed: the pending bubble rolls back, so forget the send.
                UserImageCache.shared.discard(sendId)
                self.attachmentStore.resetReviewSuppression(for: self.store.agentId)
            }
        }
    }

    // MARK: Queue

    var isQueueNonEmpty: Bool {
        if supportsHostQueue {
            // A local queue written by a build that predates the host queue stays on disk. It is
            // never uploaded into the host queue; see `flushQueuedMessage`. This lane leaves it
            // invisible; a follow-up can surface it as a local-only group so it can be edited or
            // sent again (tracked in docs/parity/UPSTREAM.md).
            return !session.agentQueue.queue(for: store.agentId).items.isEmpty
        }
        return !composerQueue.queue(for: store.agentId).isEmpty
    }

    /// Whether the composer draws the queue area. A failed load shows the retry row even when no
    /// rows have arrived; `isQueueNonEmpty` stays about rows the queue can send.
    var showsQueue: Bool {
        guard supportsHostQueue else {
            return !composerQueue.queue(for: store.agentId).isEmpty
        }
        let state = session.agentQueue.queue(for: store.agentId)
        if case .failed = state.status { return true }
        return !state.items.isEmpty
    }

    /// The host owns the queue when it advertises `features.agentMessageQueue` (daemon 0.18.2+).
    /// On an older host the client-only `MessageQueue` keeps its existing behaviour.
    var supportsHostQueue: Bool { session.agentQueue.isSupported }

    /// Long-press on the send button: holds the draft back until the running turn ends. The
    /// message keeps the attachments that are ready to send (uploaded files and forge picks);
    /// a pill still decoding or uploading stays in the tray and is not queued, as upstream's
    /// queue captures only the outgoing attachments (`actions.ts:236-262`).
    func queueDraft(attachments: [ComposerAttachmentItem]) {
        let text = trimmedDraft
        let ready = attachments.compactMap { item -> AgentAttachment? in
            switch item.phase {
            case .done(let file): .uploadedFile(file)
            case .attached(let attachment): attachment
            case .decoding, .pending, .uploading, .failed: nil
            }
        }
        // A command queued by long-press runs now, exactly as it would on a tap (upstream
        // `handleQueue` resolves the same way). It is not held in the queue.
        if runClientSlashCommandIfNeeded(attachments: ready) { return }
        guard !text.isEmpty || !ready.isEmpty else { return }
        if supportsHostQueue {
            // The host persists the row, so every client sees it and it survives a restart. The
            // local queue is not used on a supporting host.
            Task { [weak self] in
                guard let self else { return }
                let agentId = self.store.agentId
                // Subscribe before enqueuing so the host's `agent.queue.update` has somewhere to
                // land; a row queued before the first sync would otherwise wait for a reopen.
                if self.session.agentQueue.queue(for: agentId).status != .ready {
                    await self.session.agentQueue.activate(agentId: agentId)
                }
                let accepted = await self.store.enqueueOnHost(text, attachments: ready)
                guard accepted else { return }
                self.attachmentStore.consumeDoneAttachments(for: agentId)
                Haptics.medium()
            }
            return
        }
        composerQueue.mutate(store.agentId) { _ = $0.enqueue(text, attachments: ready) }
        store.draft = ""
        // The queued pills leave the tray with the message that carries them.
        attachmentStore.consumeDoneAttachments(for: store.agentId)
        Haptics.medium()
    }

    /// A turn ended: dequeue the head and send it, with the attachments it was queued with.
    /// `steer` because the agent can start a turn of its own in that same idle moment (a
    /// wake-up after background work); steering folds the message into that turn instead of
    /// interrupting it, and with no turn running the daemon starts a normal one.
    /// `Upstream: packages/app/src/runtime/host-runtime.ts:2888-2926`.
    func flushQueuedMessage() {
        // On a supporting host the queue lives there; a stale local queue from an older build is
        // never flushed into it (and never uploaded).
        guard !supportsHostQueue else { return }
        var next: MessageQueue.QueuedMessage?
        composerQueue.mutate(store.agentId) { next = $0.dequeueNext(isIdle: true) }
        guard let next else { return }
        stickToEndForSend()
        Task { [weak self] in
            guard let self else { return }
            let accepted = await self.store.sendWithAttachments(
                next.text, attachments: next.attachments, behavior: "steer",
                restoringDraftOnFailure: false)
            // The head was dequeued before the send. A send that does not land puts it back at
            // the front, so an offline or rejected flush never drops the message (upstream
            // re-queues it: `composer/actions.ts:308-334`).
            self.composerQueue.mutate(self.store.agentId) {
                if accepted == nil { $0.restore(next) }
                $0.finishSending()
            }
        }
    }

    /// Moves a queued message back into the draft (replacing it, or appending on a new line),
    /// and puts its attachments back in the tray.
    /// Returns true so the composer can focus its field.
    func editQueuedMessage(_ message: MessageQueue.QueuedMessage) -> Bool {
        var taken: MessageQueue.QueuedMessage?
        composerQueue.mutate(store.agentId) { taken = $0.take(message.id) }
        guard let taken else { return false }
        if !taken.text.isEmpty {
            if store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                store.draft = taken.text
            } else {
                store.draft += "\n" + taken.text
            }
        }
        attachmentStore.addReturned(
            taken.attachments.map(DraftAttachment.init), for: store.agentId)
        return true
    }

    /// Immediate steer of a queued message, cutting the line. The message leaves the queue
    /// before the send; a send that does not land puts it back at the front, so a failure never
    /// drops it. Upstream re-queues the item on failure
    /// (`composer/actions.ts:308-334`). The rollback does not touch the draft, which may hold
    /// the reader's own unsent text.
    func sendQueuedNow(_ message: MessageQueue.QueuedMessage) {
        var taken: MessageQueue.QueuedMessage?
        composerQueue.mutate(store.agentId) { taken = $0.take(message.id) }
        guard let taken else { return }
        stickToEndForSend()
        Haptics.send()
        Task { [weak self] in
            guard let self else { return }
            let accepted = await self.store.sendWithAttachments(
                taken.text, attachments: taken.attachments, restoringDraftOnFailure: false)
            if accepted == nil {
                self.composerQueue.mutate(self.store.agentId) { $0.restore(taken) }
            }
        }
    }

    // MARK: Host queue

    /// Withdraws a host-held row and puts its text — and its attachments as references to the
    /// files the host already holds — back into the composer. Returns true so the composer can
    /// focus its field. A row the host is already dispatching stays where it is.
    func editHostQueuedMessage(_ message: QueuedAgentMessage) async -> Bool {
        let outcome = await session.agentQueue.withdraw(
            agentId: store.agentId, messageId: message.id)
        guard let outcome else {
            showToast("Message is already sending")
            return false
        }
        switch outcome {
        case .withdrawn(let item):
            let restored = item ?? message
            if !restored.text.isEmpty {
                if store.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    store.draft = restored.text
                } else {
                    store.draft += "\n" + restored.text
                }
            }
            attachmentStore.addReturned(
                (restored.attachments ?? []).map(DraftAttachment.init), for: store.agentId)
            return true
        case .notWithdrawn(let reason):
            if reason != "not_found" { showToast("Message is already sending") }
            return false
        case .failed(let error):
            showToast(error)
            return false
        }
    }

    /// Send now on a host-held row: asks the host to promote it. Only the steer setting steers;
    /// queue and interrupt both interrupt, as upstream's `sendQueuedMessageNow`.
    func sendHostQueuedNow(_ message: QueuedAgentMessage, behavior: String) async {
        let result = await session.agentQueue.promote(
            agentId: store.agentId, messageId: message.id,
            activeTurnBehavior: behavior == "steer" ? "steer" : "interrupt")
        guard let result else {
            showToast("Message is already sending")
            return
        }
        switch result {
        case .promoted:
            stickToEndForSend()
            Haptics.send()
        case .notPromoted(let reason):
            if reason == nil { showToast("Message is already sending") }
        case .failed(let error):
            showToast(error)
        }
    }

    /// Removes a host-held row without restoring it.
    func removeHostQueuedMessage(_ message: QueuedAgentMessage) async {
        let outcome = await session.agentQueue.withdraw(
            agentId: store.agentId, messageId: message.id)
        guard let outcome else {
            showToast("Message is already sending")
            return
        }
        switch outcome {
        case .withdrawn:
            Haptics.light()
        case .notWithdrawn(let reason):
            if reason != "not_found" { showToast("Message is already sending") }
        case .failed(let error):
            showToast(error)
        }
    }

    // MARK: Saved drafts

    /// Restores the persisted draft when the conversation opens (R1.A): the text and the
    /// attachments that were in the tray, from the same store the draft screen writes to.
    /// `Upstream: packages/app/src/composer/draft/input-draft.ts:240-255`.
    func seedSavedDraft() {
        guard
            let saved = DraftStore.shared.input(for: DraftKey.agent(store.agentId))
        else { return }
        if store.draft.isEmpty, !saved.text.isEmpty {
            store.draft = saved.text
        }
        attachmentStore.restore(saved.attachments, for: store.agentId)
    }

    /// Every keystroke goes to the draft store; the store coalesces the writes (200 ms) and
    /// flushes on background, so no debounce timer lives here any more (R1.A).
    func scheduleDraftSave(_ value: String) {
        DraftStore.shared.editText(value, for: DraftKey.agent(store.agentId))
    }

}
#endif
