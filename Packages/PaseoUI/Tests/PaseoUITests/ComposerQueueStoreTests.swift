#if canImport(UIKit)
import Foundation
import PaseoStore
import Testing

@testable import PaseoUI

/// The composer queue's disk shape (CP31): a queued message, with its attachments, is there
/// after a relaunch; a restored queue is idle.
@Suite @MainActor
struct ComposerQueueStoreTests {
    private func scratchURL() -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(
            "paseo-queue-tests/\(UUID().uuidString)/composer-queues.json")
    }

    /// The write runs on the store's own serial queue, off the main actor.
    private func eventually(_ condition: @MainActor () -> Bool) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(1))
        while clock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return condition()
    }

    private var file: AgentAttachment {
        .uploadedFile(
            .init(
                id: "f1", fileName: "notes.pdf", mimeType: "application/pdf", size: 42,
                path: "/daemon/uploads/f1"))
    }

    @Test func queuedMessageWithAttachmentsSurvivesARelaunch() async {
        let url = scratchURL()
        let store = ComposerQueueStore(fileURL: url)
        store.mutate("a1") { _ = $0.enqueue("later", attachments: [file]) }

        let written = await eventually { FileManager.default.fileExists(atPath: url.path) }
        #expect(written)

        let reloaded = ComposerQueueStore(fileURL: url)
        let queue = reloaded.queue(for: "a1")
        #expect(queue.messages.map(\.text) == ["later"])
        #expect(queue.messages.first?.attachments == [file])
        #expect(!queue.isSending, "a restored queue is never mid-send")
    }

    @Test func takingAMessagePersistsTheRemoval() async {
        let url = scratchURL()
        let store = ComposerQueueStore(fileURL: url)
        store.mutate("a1") { queue in
            queue.enqueue("one")
            queue.enqueue("two")
        }
        let second = store.queue(for: "a1").messages[1].id
        store.mutate("a1") { _ = $0.take(second) }

        _ = await eventually {
            let reloaded = ComposerQueueStore(fileURL: url)
            return reloaded.queue(for: "a1").messages.map(\.text) == ["one"]
        }
        let reloaded = ComposerQueueStore(fileURL: url)
        #expect(reloaded.queue(for: "a1").messages.map(\.text) == ["one"])
    }

    @Test func anEmptyStoreStartsEmpty() {
        let store = ComposerQueueStore(fileURL: scratchURL())
        #expect(store.queue(for: "nobody").isEmpty)
    }
}
#endif
