#if canImport(UIKit)
import Foundation
import SwiftUI
import UIKit
import PaseoStore

/// M8b: the composer's queue affordances. `ComposerQueueStore` keeps one `MessageQueue` per
/// agent out of the view tree so the queue survives switching agents (the chat view is recreated
/// per agent). The messages are written to disk as they change, so a queued message — with the
/// attachments it carries — is still there after the app relaunches. The send control itself is
/// `ComposerPrimaryButton`.

/// One `MessageQueue` per agent, kept at app scope. Values are structs; mutations go through
/// `mutate(_:_:)` so reads/writes stay atomic.
@MainActor @Observable
final class ComposerQueueStore {
    static let shared = ComposerQueueStore()

    /// Application Support/Paseo/composer-queues.json, beside the drafts file.
    nonisolated static var defaultFileURL: URL? {
        URL.applicationSupportDirectory.appending(
            path: "Paseo/composer-queues.json", directoryHint: .notDirectory)
    }

    private var queues: [String: MessageQueue] = [:]
    private let fileURL: URL?
    /// The tail of the write chain: each file waits for the one before it, so writes land in
    /// order without a dispatch queue. Reads and writes stay on the main actor; the encode and
    /// the file I/O run detached.
    private var writeTail: Task<Void, Never>?

    /// `nil` keeps the store in memory (tests, previews).
    init(fileURL: URL? = ComposerQueueStore.defaultFileURL) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
            let stored = try? JSONDecoder().decode(StoredFile.self, from: data)
        {
            queues = stored.queues.mapValues { MessageQueue(messages: $0) }
        }
    }

    /// The queue for one agent. An empty value when nothing is queued.
    func queue(for agentId: String) -> MessageQueue {
        queues[agentId] ?? MessageQueue()
    }

    func mutate(_ agentId: String, _ body: (inout MessageQueue) -> Void) {
        var queue = queues[agentId] ?? MessageQueue()
        let previous = queue
        body(&queue)
        guard queue != previous else { return }
        queues[agentId] = queue
        persist()
    }

    // MARK: Persistence

    /// The messages only: `isSending` is a per-session guard, and a relaunched queue is idle.
    private func persist() {
        guard let fileURL else { return }
        let file = StoredFile(
            queues: queues.compactMapValues { queue in
                queue.isEmpty ? nil : queue.messages
            })
        let previous = writeTail
        writeTail = Task.detached(priority: .utility) {
            // Wait for the previous write so two changes cannot land out of order.
            _ = await previous?.value
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            guard let data = try? encoder.encode(file) else { return }
            do {
                try FileManager.default.createDirectory(
                    at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: fileURL, options: .atomic)
            } catch {
                // Persistence must never break queueing; the queue stays live in memory.
            }
        }
    }

    struct StoredFile: Codable, Sendable {
        var version = 1
        var queues: [String: [MessageQueue.QueuedMessage]]

        init(queues: [String: [MessageQueue.QueuedMessage]]) {
            self.queues = queues
        }

        private enum CodingKeys: String, CodingKey { case version, queues }

        /// One agent's unreadable entry (a stale shape, an attachment kind this build cannot
        /// decode) drops that queue alone rather than the whole file.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = (try? container.decode(Int.self, forKey: .version)) ?? 1
            guard
                let byAgent = try? container.nestedContainer(
                    keyedBy: AgentKey.self, forKey: .queues)
            else {
                queues = [:]
                return
            }
            var restored: [String: [MessageQueue.QueuedMessage]] = [:]
            for key in byAgent.allKeys {
                if let messages = try? byAgent.decode(
                    [MessageQueue.QueuedMessage].self, forKey: key)
                {
                    restored[key.stringValue] = messages
                }
            }
            queues = restored
        }
    }
}

/// The agent id keys of the stored map.
private struct AgentKey: CodingKey {
    var stringValue: String
    var intValue: Int? { nil }
    init?(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { return nil }
}
#endif
