#if canImport(UIKit)
import PaseoProtocol
import SwiftUI
import UIKit

/// The host-held queue above the composer: a held banner and the rows, in send order. The list
/// scrolls inside a capped frame, so a long queue gives up height before the message input does.
/// Upstream 6fffbb8c18 `packages/app/src/composer/queue/track.tsx`.
struct HostQueueTrack: View {
    let controller: ChatController
    @Binding var focused: Bool
    let sendBehavior: DefaultSendBehavior

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var cap: CGFloat { QueueHeightCap.value(for: horizontalSizeClass) }

    var body: some View {
        let state = controller.session.agentQueue.queue(for: controller.store.agentId)
        VStack(alignment: .leading, spacing: Space.xs) {
            if let notice = HostQueuePresentation.notice(
                held: state.held, itemCount: state.items.count)
            {
                HStack(spacing: Space.sm) {
                    Image(systemName: "pause")
                        .font(.glyph(.small, weight: .medium))
                        .foregroundStyle(Palette.tertiaryInk)
                        .fixedSize()
                        .accessibilityHidden(true)
                    Text(notice)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.tertiaryInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(state.items) { message in
                        HostQueueRow(
                            row: row(for: message, busy: state.isBusy(message.id)),
                            onEdit: { edit(message) },
                            onSendNow: { sendNow(message) },
                            onRemove: { remove(message) })
                    }
                }
            }
            .frame(maxHeight: cap)
            .scrollIndicators(.visible)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .padding(.bottom, 6)
    }

    private func row(for message: QueuedAgentMessage, busy: Bool) -> HostQueuePresentation.Row {
        HostQueuePresentation.row(
            for: message,
            agentTitle: { [weak controller] agentId in
                controller?.session.agents.first { $0.id == agentId }?.title
            },
            providerLabel: { [weak controller] provider in
                controller?.session.agentControl.provider(provider)?.label
            },
            busy: busy)
    }

    private func edit(_ message: QueuedAgentMessage) {
        Task {
            if await controller.editHostQueuedMessage(message) { focused = true }
        }
    }

    private func sendNow(_ message: QueuedAgentMessage) {
        Task { await controller.sendHostQueuedNow(message, behavior: sendBehavior.rawValue) }
    }

    private func remove(_ message: QueuedAgentMessage) {
        Task { await controller.removeHostQueuedMessage(message) }
    }
}
#endif
