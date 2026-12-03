import Foundation
import PaseoKit
import PaseoProtocol

// T12 additions to ConversationStore. Kept out of HostSession.swift so parallel tickets only see
// a stored property and one routing line there.

extension ConversationStore {
    /// Sends text with inline images and/or structured attachments. Shows the same optimistic
    /// bubble as `send(_:)`; attachments alone (empty text) are allowed. When the agent is
    /// running the plain call steers; pass `behavior: "interrupt"` to interrupt instead.
    ///
    /// File attachments must already exist on the daemon (`uploaded_file`); the byte upload is a
    /// separate `file.upload.request` + binary-frame flow.
    ///
    /// Returns the send's id (generated when `clientId` is nil): the caller keys
    /// this device's sent-image thumbnails by it (Phase C §9.5).
    ///
    /// `restoringDraftOnFailure` is false for a caller that restores the message somewhere else
    /// (the composer queue puts it back in the queue), so the rollback does not also copy its
    /// text into the draft.
    @discardableResult
    public func sendWithAttachments(
        _ text: String, images: [ImageAttachment] = [], attachments: [AgentAttachment] = [],
        behavior: String? = nil, clientId: String? = nil,
        restoringDraftOnFailure: Bool = true
    ) async -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !images.isEmpty || !attachments.isEmpty, let client else { return nil }

        let clientId = clientId ?? UUID().uuidString
        // A staged provider switch routes the prompt (and its images/attachments) through
        // `agent.provider.switch.request`; the plain send below is the no-switch fallback.
        if let accepted = await sendStagedProviderSwitch(
            text: trimmed, images: images, attachments: attachments, clientId: clientId,
            restoringDraftOnFailure: restoringDraftOnFailure)
        {
            return accepted ? clientId : nil
        }
        showPendingSend(
            text: trimmed, clientId: clientId, timestamp: Self.nowTimestamp())
        if !trimmed.isEmpty, trimmed == draft.trimmingCharacters(in: .whitespacesAndNewlines) {
            draft = ""
        }

        do {
            let response = try await client.send(
                SendAgentMessageRequest(
                    agentId: agentId,
                    text: trimmed,
                    messageId: clientId,
                    activeTurnBehavior: behavior ?? (isRunning ? "steer" : nil),
                    images: images.isEmpty ? nil : images,
                    attachments: attachments.isEmpty ? nil : attachments),
                timeout: SendAgentMessageRequest.timeout)
            if response.accepted {
                markSendAccepted()
                return clientId
            } else {
                rollBackSend(
                    clientId: clientId, text: trimmed,
                    error: response.error ?? "The daemon rejected the message.",
                    restoringDraft: restoringDraftOnFailure)
            }
        } catch {
            rollBackSend(
                clientId: clientId, text: trimmed, error: conversationErrorText(error),
                restoringDraft: restoringDraftOnFailure)
        }
        // Refused or failed: the pending bubble is rolled back, so no images.
        return nil
    }

    /// Asks a host with `features.agentMessageQueue` to hold a message in its durable queue. The
    /// host owns the row from here: it survives a restart and appears on every client. Nothing is
    /// added to the timeline optimistically — a queued message is not part of the conversation
    /// until the host dispatches it. Returns whether the host accepted it.
    ///
    /// Upstream: `composer/actions.ts` queues through `send_agent_message` with
    /// `activeTurnBehavior: "queue"` (6fffbb8c18); the response carries the queued id.
    @discardableResult
    public func enqueueOnHost(
        _ text: String, attachments: [AgentAttachment] = []
    ) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || !attachments.isEmpty, let client else { return false }
        // A second long-press while the first answer is in flight would queue the same draft
        // twice; the host assigns both rows distinct ids, so nothing downstream would dedupe them.
        guard !hostEnqueueInFlight else { return false }
        hostEnqueueInFlight = true
        defer { hostEnqueueInFlight = false }
        do {
            let response = try await client.send(
                SendAgentMessageRequest(
                    agentId: agentId,
                    text: trimmed,
                    messageId: UUID().uuidString,
                    activeTurnBehavior: "queue",
                    attachments: attachments.isEmpty ? nil : attachments))
            guard response.accepted else {
                actionError = response.error ?? "The daemon rejected the message."
                return false
            }
            actionError = nil
            if trimmed == draft.trimmingCharacters(in: .whitespacesAndNewlines) {
                draft = ""
            }
            return true
        } catch {
            actionError = conversationErrorText(error)
            return false
        }
    }

    /// Called once per `server_info` and when a conversation opens.
    internal func update(serverInfo info: ServerInfo?) {
        subagents.update(serverInfo: info)
        backgroundWork.update(serverInfo: info)
        promptOutline.update(serverInfo: info)
        // `features.providerSwitching` / `features.agentMessageQueue`; absent on 0.17.4, where
        // every switch control stays hidden.
        providerSwitch.update(serverInfo: info)
    }

    /// Routes one unsolicited message; ignores types and parents that are not ours.
    internal func handleSubagentUpdate(messageType: String, raw: Data) {
        _ = subagents.handle(messageType: messageType, raw: raw)
    }

    /// Provider subagent updates are not replayed, so refetch after a reconnect.
    internal func reloadSubagents() async {
        await subagents.load()
    }
}

extension HostSession {
    /// Paseo-managed subagents: ordinary, non-archived agents labelled with this parent id.
    /// Provider-managed children are `ConversationStore.subagents.items` instead; they have no
    /// agent rows and no lifecycle actions.
    public func subagents(of parentAgentId: String) -> [AgentSnapshot] {
        agents.filter { AgentParentLabel.parent(of: $0.labels) == parentAgentId }
    }
}
