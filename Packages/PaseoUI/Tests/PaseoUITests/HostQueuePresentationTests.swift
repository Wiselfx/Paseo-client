#if canImport(UIKit)
import Foundation
import PaseoProtocol
import Testing

@testable import PaseoUI

/// The host queue row's sender rules (upstream 6fffbb8c18 `composer/queue/view.ts`).
@Suite struct HostQueuePresentationTests {
    private func message(
        id: String = "m1", text: String = "hello", sender: QueuedMessageSender = .user,
        attachments: [AgentAttachment]? = nil, state: QueuedAgentMessage.State = .queued,
        providerSwitch: QueuedProviderSwitch? = nil
    ) -> QueuedAgentMessage {
        QueuedAgentMessage(
            id: id, seq: 1, enqueuedAt: "", text: text, attachments: attachments,
            sender: sender, state: state, providerSwitch: providerSwitch)
    }

    private func row(
        _ message: QueuedAgentMessage, busy: Bool = false
    ) -> HostQueuePresentation.Row {
        HostQueuePresentation.row(
            for: message,
            agentTitle: { $0 == "agent-1" ? "Worker" : nil },
            providerLabel: { $0 == "codex" ? "Codex" : nil },
            busy: busy)
    }

    @Test func theReadersOwnMessageHasNoLabelAndCanBeEdited() {
        let row = row(message())
        #expect(row.label == nil)
        #expect(row.icon == nil)
        #expect(row.preview == "hello")
        #expect(row.canEdit)
        #expect(!row.disabled)
    }

    @Test func anAgentMessageNamesItsKnownAgent() {
        let sender = QueuedMessageSender.agentMessage(
            agentId: "agent-1", serverId: "host", title: "Old title")
        let row = row(message(text: "  worker  finished\n", sender: sender))
        #expect(row.label == "Sent by Worker")
        #expect(row.icon == .agent)
        #expect(row.preview == "worker finished")
        #expect(!row.canEdit)
    }

    @Test func aNotificationUsesItsEvent() {
        func label(event: String) -> String? {
            row(message(
                sender: .agentNotification(
                    agentId: "agent-1", serverId: nil, title: nil, event: event))).label
        }
        #expect(label(event: "finished") == "Worker finished")
        #expect(label(event: "errored") == "Worker errored")
        #expect(label(event: "permission-required") == "Worker needs permission")
        #expect(label(event: "closed") == "Worker closed")
        #expect(label(event: "future") == "Worker sent a notification")
    }

    @Test func aChangeRequestUpdateNamesMergeVersusPull() {
        let pull = row(message(
            text: "body", sender: .changeRequestUpdate(url: "https://example.com/pull/1")))
        #expect(pull.label == "Change request update")
        #expect(pull.icon == .changeRequest)
        #expect(pull.preview == "https://example.com/pull/1")

        let merge = row(message(
            sender: .changeRequestUpdate(url: "https://example.com/merge_requests/1")))
        #expect(merge.label == "Merge request update")
    }

    @Test func attachmentsAndAProviderSwitchAreNamed() {
        let file = AgentAttachment.uploadedFile(
            .init(
                id: "f1", fileName: "notes.pdf", mimeType: "application/pdf", size: 42,
                path: "/daemon/uploads/f1"))
        let row = row(message(
            attachments: [file],
            providerSwitch: QueuedProviderSwitch(provider: "codex", model: "gpt-5")))
        #expect(row.attachmentLabel == "1 attachment")
        #expect(row.switchLabel == "Switches to Codex")
    }

    @Test func aDispatchingOrBusyRowTakesNoCommand() {
        #expect(row(message(state: .dispatching)).disabled)
        #expect(row(message(), busy: true).disabled)
    }

    @Test func heldNoticeOnlyShowsWithRows() {
        #expect(HostQueuePresentation.notice(held: true, itemCount: 2)?.contains("Paused") == true)
        #expect(HostQueuePresentation.notice(held: false, itemCount: 2) == nil)
        #expect(HostQueuePresentation.notice(held: true, itemCount: 0) == nil)
    }
}
#endif
