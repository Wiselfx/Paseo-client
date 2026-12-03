#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// "Send feedback (N)": sends the displayed diff's review drafts to a workspace agent (the open
/// chat's by default), and offers to clear drafts that no longer match the diff. While drafts
/// exist, the same drafts are published into the workspace agents' composers as one editable
/// "Review" pill, so the reader can add their own prompt or remove it before sending. Renders
/// nothing (but keeps that pill in sync) without drafts.
struct ChangesSendFeedbackBar: View {
    let session: HostSession
    let checkout: CheckoutStore
    let extras: WorkspaceGitExtras
    /// The open chat's agent, the default recipient.
    let agentId: String?
    let reviewKey: WorkspaceReviewDraftKey
    let compare: ChangesCompare
    let baseRef: String?

    @Environment(\.toast) private var toast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var feedbackError: String?
    /// One send per batch: a second tap while the first is in flight would rebuild the same
    /// review attachment from the same comments and send it again.
    @State private var isSending = false
    @State private var confirmClearStale = false
    /// Rebuilt only when the drafts or the diff change, not on every body evaluation.
    @State private var stale: [WorkspaceReviewDraftComment] = []

    var body: some View {
        let draftCount = WorkspaceReviewDrafts.shared.count(for: reviewKey)
        Group {
            if draftCount > 0 {
                VStack(alignment: .leading, spacing: Space.xs) {
                    HStack(spacing: Space.sm) {
                        if let defaultRecipient {
                            sendButton(to: defaultRecipient, draftCount: draftCount)
                        } else {
                            Text("Open an agent in this workspace to send feedback.")
                                .font(.paseo(.caption))
                                .foregroundStyle(Palette.secondaryInk)
                        }
                        if let feedbackError {
                            Text(feedbackError)
                                .font(.paseo(.caption))
                                .foregroundStyle(Palette.failureInk)
                                .lineLimit(2)
                        }
                    }
                    .padding(.top, Space.xs)
                    // The stale set is computed in `.task(id: reviewSync)`, never in body: the
                    // builder walks every draft and the diff files.
                    if !stale.isEmpty {
                        HStack(spacing: 6) {
                            Text(
                                "^[\(stale.count) comment](inflect: true) no longer matching this diff"
                            )
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.secondaryInk)
                            Button("Clear") {
                                confirmClearStale = true
                            }
                            .font(.paseo(.caption, weight: .medium))
                            .buttonStyle(.paseoPress)
                            .frame(minHeight: Metrics.hitSize)
                            .contentShape(.rect)
                            .accessibilityLabel("Clear stale comments")
                            .accessibilityIdentifier("changes.staleDrafts.clear")
                            .confirmationDialog(
                                "Delete stale comments?",
                                isPresented: $confirmClearStale,
                                titleVisibility: .visible
                            ) {
                                Button("Delete", role: .destructive) { clearStale() }
                                Button("Keep", role: .cancel) {}
                            } message: {
                                Text("These comments no longer match the diff.")
                            }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(
            Motion.fade.resolved(reduceMotion: reduceMotion), value: draftCount > 0)
        .task(id: reviewSync) {
            stale = staleDrafts
            publishReviewPill()
        }
    }

    /// What a mounted Changes page publishes into the workspace's composers: the review drafts
    /// become one editable pill in each agent composer there (upstream publishes the attachment
    /// into the workspace scope too). The id tracks every draft edit and diff reload, so the
    /// pill's content follows them.
    private struct ReviewSync: Hashable {
        let agentIds: [String]
        let key: WorkspaceReviewDraftKey
        let mode: String
        let baseRef: String?
        let diffPhase: String
        /// The diff's revision, not its files: it changes on every reload without making every
        /// body pass compare the whole diff.
        let revision: Int
        let comments: [WorkspaceReviewDraftComment]
    }

    private var reviewSync: ReviewSync {
        ReviewSync(
            agentIds: recipients.map(\.id), key: reviewKey, mode: compare.mode, baseRef: baseRef,
            diffPhase: diffPhaseToken, revision: extras.snapshot?.revision ?? -1,
            comments: WorkspaceReviewDrafts.shared.comments(for: reviewKey))
    }

    /// `WorkspaceGitExtras.DiffPhase` is not `Hashable`; the id only needs to change when it does.
    private var diffPhaseToken: String {
        switch extras.diffPhase {
        case .idle: "idle"
        case .loading: "loading"
        case .ready: "ready"
        case .failed: "failed"
        }
    }

    /// Mirrors the drafts into the workspace's composers as editable pills (upstream's workspace
    /// review attachment). Nothing is published while the diff is still loading; a scope that
    /// emptied removes the pills.
    ///
    /// Deliberate deviation: the pill is not cleared when this page unmounts. On iPhone the panel
    /// closes to add a prompt to the review, so the pill must outlive the panel; it can therefore
    /// outlive the working tree it snapshotted until the diff scope changes or is sent.
    private func publishReviewPill() {
        let comments = WorkspaceReviewDrafts.shared.comments(for: reviewKey)
        guard !comments.isEmpty else {
            clearReviewPills()
            return
        }
        // A reload keeps the previous pill (no flicker); a failed diff has nothing to anchor
        // to, so the pill goes.
        switch extras.diffPhase {
        case .ready: break
        case .failed:
            clearReviewPills()
            return
        case .idle, .loading: return
        }
        let attachment = WorkspaceReviewAttachmentBuilder.buildAttachment(
            comments: comments, files: extras.files, cwd: checkout.cwd,
            mode: compare.mode, baseRef: baseRef)
        // The workspace scope: the draft composer reads this directly (it has no agent id yet),
        // and it is upstream's workspace-scoped attachment.
        WorkspaceReviewPillStore.shared.set(
            attachment.map { WorkspaceReviewPill(key: reviewKey, attachment: $0) },
            forWorkspace: checkout.workspaceId)
        // Each agent composer in the workspace mirrors its own copy.
        for id in recipients.map(\.id) {
            ComposerAttachmentStore.shared.syncReview(
                attachment, reviewDraftKey: reviewKey, for: id)
        }
    }

    /// The current diff has no review to show: retire the workspace's pill from every composer.
    private func clearReviewPills() {
        WorkspaceReviewPillStore.shared.set(nil, forWorkspace: checkout.workspaceId)
        for id in recipients.map(\.id) {
            ComposerAttachmentStore.shared.clearReview(reviewKey, for: id)
        }
    }

    private func sendButton(to defaultRecipient: AgentSnapshot, draftCount: Int) -> some View {
        HStack(spacing: 0) {
            Button {
                Task { await sendFeedback(to: defaultRecipient) }
            } label: {
                HStack(spacing: 6) {
                    if isSending {
                        InlineProgress()
                    } else {
                        Image(systemName: "paperplane")
                            .font(.glyph(.small, weight: .medium))
                    }
                    Text("Send feedback (\(PaseoFormat.integer(draftCount)))")
                        .font(.paseo(.footnote, weight: .semibold))
                }
                .foregroundStyle(Palette.background)
                .padding(.leading, Space.lg)
                .padding(.trailing, Space.md)
                .frame(minHeight: 44)
            }
            .buttonStyle(.paseoPress)
            .disabled(isSending)
            .accessibilityLabel(
                Text(
                    "Send feedback to \(agentTitle(defaultRecipient)), ^[\(draftCount) comment](inflect: true)"
                ))
            if recipients.count > 1 {
                Menu {
                    ForEach(recipients) { agent in
                        Button {
                            Task { await sendFeedback(to: agent) }
                        } label: {
                            if agent.id == agentId {
                                Label("\(agentTitle(agent)) (this chat)", systemImage: "checkmark")
                            } else {
                                Text(agentTitle(agent))
                            }
                        }
                    }
                } label: {
                    Label("Choose an agent to send feedback", systemImage: "chevron.down")
                        .labelStyle(.iconOnly)
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(Palette.background)
                        .padding(.trailing, Space.sm)
                        .frame(minHeight: 44)
                        .contentShape(.rect)
                }
                .disabled(isSending)
            }
        }
        .background(Palette.ink, in: .capsule)
        .animation(Motion.feedback.resolved(reduceMotion: reduceMotion), value: isSending)
    }

    /// The agents in this workspace; the open chat's agent is the default recipient.
    private var recipients: [AgentSnapshot] {
        session.agents.filter { $0.workspaceId == checkout.workspaceId }
    }

    private var defaultRecipient: AgentSnapshot? {
        let all = recipients
        if let agentId, let current = all.first(where: { $0.id == agentId }) { return current }
        return all.first
    }

    /// Drafts whose anchor is gone from the current diff (M3k follow-up): invisible in the
    /// diff, skipped by the attachment builder. Only meaningful once the diff is ready —
    /// before that, an empty file list would make every draft look stale.
    private var staleDrafts: [WorkspaceReviewDraftComment] {
        guard extras.diffPhase == .ready else { return [] }
        let scoped = WorkspaceReviewDrafts.shared.comments(for: reviewKey)
        guard !scoped.isEmpty else { return [] }
        let built = WorkspaceReviewAttachmentBuilder.buildAll(
            comments: scoped, files: extras.files, cwd: checkout.cwd,
            mode: compare.mode, baseRef: baseRef)
        let sentIds = Set((built?.1 ?? []).map(\.id))
        return scoped.filter { !sentIds.contains($0.id) }
    }

    private func clearStale() {
        for draft in stale {
            WorkspaceReviewDrafts.shared.delete(key: reviewKey, id: draft.id)
        }
        stale = []
    }

    private func agentTitle(_ agent: AgentSnapshot) -> String {
        let title = agent.title?.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.map { $0.isEmpty ? "Agent" : $0 } ?? "Agent"
    }

    /// Sends the current diff's drafts as one `review` attachment on one prompt. Drafts that were
    /// attached are cleared only when the daemon accepts the message.
    private func sendFeedback(to agent: AgentSnapshot) async {
        guard !isSending else { return }
        isSending = true
        defer { isSending = false }
        feedbackError = nil
        let scoped = WorkspaceReviewDrafts.shared.comments(for: reviewKey)
        guard !scoped.isEmpty else { return }
        guard let (attachment, sent) = WorkspaceReviewAttachmentBuilder.buildAll(
            comments: scoped, files: extras.files, cwd: checkout.cwd,
            mode: compare.mode, baseRef: baseRef)
        else {
            feedbackError = "Saved comments no longer match this diff."
            Haptics.failure()
            return
        }
        let conversation = session.conversation(for: agent.id)
        await conversation.sendWithAttachments(
            "Please address this code review.",
            attachments: [.review(attachment)])
        if let error = conversation.actionError {
            feedbackError = error
            Haptics.failure()
            return
        }
        WorkspaceReviewDrafts.shared.clearSent(key: reviewKey, comments: sent)
        feedbackError = nil
        Haptics.send()
        toast?.show("Feedback sent to \(agentTitle(agent))")
    }
}
#endif
