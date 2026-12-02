#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The queued messages above the card, one row each. On a host with `features.agentMessageQueue`
/// the host owns the queue and this shows its rows; on an older host it shows the client-only
/// queue. Either way the list scrolls in a capped frame.
struct ComposerQueueStack: View {
    let controller: ChatController
    @Binding var focused: Bool
    let sendBehavior: DefaultSendBehavior

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        if controller.supportsHostQueue {
            HostQueueTrack(
                controller: controller, focused: $focused, sendBehavior: sendBehavior)
        } else {
            // The client-only queue (daemon 0.17.4), in the same capped frame.
            let queue = controller.composerQueue.queue(for: controller.store.agentId)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(queue.messages) { message in
                        QueueRow(
                            message: message,
                            onEdit: {
                                if controller.editQueuedMessage(message) { focused = true }
                            },
                            onSendNow: { controller.sendQueuedNow(message) })
                    }
                }
            }
            .frame(maxHeight: QueueHeightCap.value(for: horizontalSizeClass))
            .scrollIndicators(.visible)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
            .padding(.bottom, 6)
        }
    }
}
#endif
