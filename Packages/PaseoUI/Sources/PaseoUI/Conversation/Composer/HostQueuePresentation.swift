import Foundation
import PaseoProtocol

/// What one row of the host's message queue says. Pure presentation so the sender rules can be
/// tested without a view; `HostQueueRow` draws the result.
///
/// Upstream 6fffbb8c18: `packages/app/src/composer/queue/view.ts` (`presentSender`,
/// `presentQueue`). The icon never shrinks for a long name: the label truncates instead.
struct HostQueuePresentation {
    enum Icon: Equatable {
        case agent
        case changeRequest
    }

    struct Row: Equatable {
        var id: String
        var icon: Icon?
        /// Who queued it. Nil for the reader's own messages.
        var label: String?
        var preview: String
        var attachmentLabel: String?
        var switchLabel: String?
        var canEdit: Bool
        var disabled: Bool
    }

    /// The sender's row title, or nil for the reader's own message.
    static func row(
        for message: QueuedAgentMessage,
        agentTitle: (String) -> String?,
        providerLabel: (String) -> String?,
        busy: Bool
    ) -> Row {
        let sender = senderParts(for: message.sender, agentTitle: agentTitle)
        // Agent rows are written with blank lines and Markdown; run them together so a two-line
        // preview carries text (upstream `view.ts` `replace(/\s+/g, " ")`). The reader's own text
        // is shown exactly as typed.
        let preview: String =
            switch message.sender {
            case .changeRequestUpdate(let url): url
            case .agentMessage, .agentNotification: Self.collapseWhitespace(message.text)
            case .user, .unknown: message.text
            }
        return Row(
            id: message.id,
            icon: sender.icon,
            label: sender.label,
            preview: preview,
            attachmentLabel: attachmentLabel(for: message.attachments ?? []),
            switchLabel: message.providerSwitch.map {
                "Switches to \(providerLabel($0.provider) ?? $0.provider)"
            },
            canEdit: message.sender == .user,
            disabled: busy || message.state == .dispatching)
    }

    /// The held banner. Nil when nothing is paused or there is nothing to pause.
    static func notice(held: Bool, itemCount: Int) -> String? {
        guard held, itemCount > 0 else { return nil }
        return "Queue paused until you send a message"
    }

    private static func senderParts(
        for sender: QueuedMessageSender, agentTitle: (String) -> String?
    ) -> (icon: Icon?, label: String?) {
        switch sender {
        case .user:
            return (nil, nil)
        case .changeRequestUpdate(let url):
            let merge = url.contains("/merge_requests/")
            return (.changeRequest, merge ? "MR update" : "PR update")
        case .agentMessage(let agentId, _, let title):
            let name = agentTitle(agentId) ?? title ?? agentId
            return (.agent, "Sent by \(name)")
        case .agentNotification(let agentId, _, let title, let event):
            let name = agentTitle(agentId) ?? title ?? agentId
            let action: String =
                switch event {
                case "finished": "finished"
                case "errored": "errored"
                case "permission-required": "needs permission"
                case "closed": "closed"
                default: "sent a notification"
                }
            return (.agent, "\(name) \(action)")
        case .unknown:
            return (nil, nil)
        }
    }

    private static func attachmentLabel(for attachments: [AgentAttachment]) -> String? {
        guard !attachments.isEmpty else { return nil }
        return attachments.count == 1 ? "1 attachment" : "\(attachments.count) attachments"
    }

    /// Agent messages are written with blank lines and Markdown; run them together so a two-line
    /// preview carries text (upstream `view.ts` `replace(/\s+/g, " ")`).
    private static func collapseWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}
