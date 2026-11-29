#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The queued messages above the card, one row each. Reads the queue itself, so the composer's
/// body does not.
struct ComposerQueueStack: View {
    let controller: ChatController
    @Binding var focused: Bool

    var body: some View {
        let queue = controller.composerQueue.queue(for: controller.store.agentId)
        VStack(alignment: .leading, spacing: 2) {
            // The whole track, in order: upstream maps every queued message and has no cap or
            // "+N more" summary (`composer/index.tsx:417-433`).
            ForEach(queue.messages) { message in
                QueueRow(
                    message: message,
                    onEdit: {
                        if controller.editQueuedMessage(message) { focused = true }
                    },
                    onSendNow: { controller.sendQueuedNow(message) })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .padding(.bottom, 6)
    }
}
#endif
