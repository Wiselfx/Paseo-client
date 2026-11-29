import Foundation
import PaseoProtocol

/// A client-side queue of messages waiting for the running turn to end. One instance per agent.
///
/// While a turn runs, a plain send still steers (`activeTurnBehavior: "steer"`); the queue is the
/// alternative for "hold this until the turn is done". Each idle edge sends the head of the
/// queue; the caller must call `finishSending()` when that send settles so a later idle edge
/// can flush the next message.
///
/// A queued message carries its attachments exactly as they were when it was queued
/// (`Upstream: packages/app/src/composer/actions.ts:236-262`): the daemon-side references
/// (`uploaded_file`) and the structured forge picks, so a send from the queue is the same send
/// the composer would have made.
///
/// Pure logic, no I/O: persistence is the caller's choice (`ComposerQueueStore` keeps the
/// messages across relaunch).
public struct MessageQueue: Sendable, Equatable {
    public struct QueuedMessage: Sendable, Equatable, Identifiable, Codable {
        public let id: UUID
        public var text: String
        /// What rides with the message: uploaded files and forge picks. Empty for text only.
        public var attachments: [AgentAttachment]

        public init(text: String, attachments: [AgentAttachment] = [], id: UUID = UUID()) {
            self.id = id
            self.text = text
            self.attachments = attachments
        }
    }

    public private(set) var messages: [QueuedMessage] = []
    /// True while a dequeued message's send is in flight. Guards the idle-edge flush so an
    /// `activeTurnId` flicker (idle → running → idle in quick succession) can't double-send.
    public private(set) var isSending = false

    public init() {}

    /// A queue restored from disk. `isSending` is per-session: a restored queue is never
    /// mid-send.
    public init(messages: [QueuedMessage]) {
        self.messages = messages
    }

    public var isEmpty: Bool { messages.isEmpty }
    public var count: Int { messages.count }
    /// The head of the queue, without removing it. Nil while a send is in flight.
    public var head: QueuedMessage? { messages.first }

    /// Adds a message. Empty or whitespace-only text is rejected unless the message carries
    /// attachments (upstream: `queueComposerMessage`, `actions.ts:236-262`); the trimmed text is
    /// stored either way.
    @discardableResult
    public mutating func enqueue(_ text: String, attachments: [AgentAttachment] = []) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty else { return false }
        messages.append(QueuedMessage(text: trimmed, attachments: attachments))
        return true
    }

    /// Replaces a queued message's text with the trimmed value. Returns false when the id is
    /// unknown or the text is empty.
    @discardableResult
    public mutating func edit(_ id: QueuedMessage.ID, to text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return false }
        messages[index].text = trimmed
        return true
    }

    /// Removes a message.
    public mutating func remove(_ id: QueuedMessage.ID) {
        messages.removeAll { $0.id == id }
    }

    /// Puts a message back at the front, keeping its id and attachments. "Send now" takes its
    /// message out before the send; a send that does not land restores it here, ahead of the
    /// rest, so a failure never drops it. Upstream re-queues the item on failure
    /// (`composer/actions.ts:308-334`). Removing the id first keeps a repeated restore from
    /// duplicating the row.
    public mutating func restore(_ message: QueuedMessage) {
        messages.removeAll { $0.id == message.id }
        messages.insert(message, at: 0)
    }

    /// Removes and returns a message — its text and the attachments it carries — for "Edit"
    /// (back into the draft) and "Send now". Works for any position and regardless of
    /// `isSending`. Nil when the id is unknown.
    public mutating func take(_ id: QueuedMessage.ID) -> QueuedMessage? {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return nil }
        return messages.remove(at: index)
    }

    /// Idle-edge dequeue: pops the head only when idle and no send is in flight, and marks the
    /// send busy. Two nil edges in a row therefore yield exactly one message.
    public mutating func dequeueNext(isIdle: Bool) -> QueuedMessage? {
        guard isIdle, !isSending, let next = messages.first else { return nil }
        messages.removeFirst()
        isSending = true
        return next
    }

    /// Called by the caller when the send of a dequeued message settles (accepted or failed).
    public mutating func finishSending() {
        isSending = false
    }
}
