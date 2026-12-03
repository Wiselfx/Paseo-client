#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The queued messages above the card, one row each. On a host with `features.agentMessageQueue`
/// the host owns the queue and this shows its rows; on an older host it shows the client-only
/// queue. Either way the list takes its content height until the cap, then scrolls.
struct ComposerQueueStack: View {
    let controller: ChatController
    @Binding var focused: Bool
    let sendBehavior: DefaultSendBehavior

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if controller.supportsHostQueue {
            HostQueueTrack(
                controller: controller, focused: $focused, sendBehavior: sendBehavior)
        } else {
            // The client-only queue (daemon 0.17.4), in the same content-sized, capped frame.
            let queue = controller.composerQueue.queue(for: controller.store.agentId)
            QueueTrackScroll(cap: QueueHeightCap.value(for: horizontalSizeClass)) {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(queue.messages) { message in
                        QueueRow(
                            message: message,
                            onEdit: {
                                if controller.editQueuedMessage(message) { focused = true }
                            },
                            onSendNow: { controller.sendQueuedNow(message) })
                        // A row arrives and leaves at the bottom, in place, one disclosure.
                        .transition(
                            reduceMotion
                                ? .opacity
                                : .move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(
                    Motion.disclosure.resolved(reduceMotion: reduceMotion),
                    value: queue.messages.count)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
            .padding(.bottom, 6)
        }
    }
}
#endif
