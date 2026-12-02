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
        // Only rows with an agent sender need the agent list, so a queue of the reader's own
        // messages never subscribes this view to every agent update.
        let titles = agentTitles(neededBy: state.items)
        VStack(alignment: .leading, spacing: Space.xs) {
            if case .failed(let message) = state.status {
                HostQueueErrorRow(message: message, onRetry: retry)
            }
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
            if !state.items.isEmpty {
                QueueTrackScroll(cap: cap) {
                    VStack(spacing: 0) {
                        ForEach(state.items) { message in
                            HostQueueRow(
                                row: row(for: message, busy: state.isBusy(message.id),
                                    titles: titles),
                                onEdit: { edit(message) },
                                onSendNow: { sendNow(message) },
                                onRemove: { remove(message) })
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
        .padding(.bottom, 6)
    }

    /// Every agent title once per body, and only when a row names an agent, so a row does not
    /// search the agent list for each sender.
    private func agentTitles(neededBy items: [QueuedAgentMessage]) -> [String: String] {
        let ids = Set(items.compactMap { $0.sender.agentId })
        guard !ids.isEmpty else { return [:] }
        var titles: [String: String] = [:]
        for agent in controller.session.agents where ids.contains(agent.id) {
            if let title = agent.title { titles[agent.id] = title }
        }
        return titles
    }

    private func row(
        for message: QueuedAgentMessage, busy: Bool, titles: [String: String]
    ) -> HostQueuePresentation.Row {
        HostQueuePresentation.row(
            for: message,
            agentTitle: { titles[$0] },
            providerLabel: { provider in
                controller.session.agentControl.provider(provider)?.label
            },
            busy: busy)
    }

    private func retry() {
        let agentId = controller.store.agentId
        Task { await controller.session.agentQueue.activate(agentId: agentId) }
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

private extension QueuedMessageSender {
    /// The agent this sender names, when a row's label needs its title.
    var agentId: String? {
        switch self {
        case .agentMessage(let agentId, _, _), .agentNotification(let agentId, _, _, _):
            agentId.isEmpty ? nil : agentId
        case .user, .changeRequestUpdate, .unknown:
            nil
        }
    }
}
#endif
