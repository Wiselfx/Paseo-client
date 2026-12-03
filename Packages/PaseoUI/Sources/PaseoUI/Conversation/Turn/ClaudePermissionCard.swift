#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI
import UIKit

/// One pending permission request, inline in the transcript. Answers through the store; the card
/// disappears when the daemon reports the resolution, not optimistically. This view also reports
/// what it answered, so `ClaudeChatView` can keep a quiet line in place of the card afterwards
/// (the store drops resolved requests without remembering the answer).
struct ClaudePermissionCard: View {
    let request: AgentPermissionRequest
    let store: ConversationStore
    /// Fired once the daemon confirms a tap's answer; the focus record is that this client answered.
    let onAnswered: (AnsweredPermission) -> Void

    /// The chosen answer while the daemon confirms: the card shows its pending state there,
    /// never a resolution line (D8 — the line appears only after the request leaves
    /// `pendingPermissions`). Keyed by action identity, not button title, so two answers that
    /// read the same never both light up.
    @State private var pendingAnswer: PermissionAnswerKey?
    /// The last answer was not confirmed, so the buttons are live again. The question
    /// card shows the reason above them; answering again clears it.
    @State private var responseError: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var answering: Bool { pendingAnswer != nil }

    private var isPlan: Bool { request.kind == .plan }

    var body: some View {
        Group {
            // Pi `ask_user`-style payloads parse; anything else degrades to the generic tool card.
            if let form = QuestionForm(input: request.input) {
                PermissionQuestionCard(
                    form: form, request: request, pendingAnswer: pendingAnswer,
                    responseError: responseError, onAnswer: answer)
            } else if isPlan, let planText = PermissionPlanCard.planMarkdown(for: request) {
                // The plan card draws its own chrome (`PlanCard`); a second wrapper would double it.
                PermissionPlanCard(
                    request: request, planText: planText, pendingAnswer: pendingAnswer,
                    onAnswer: answer)
            } else {
                // A plan request with no plan text falls back to the generic card, as upstream
                // does (`view.tsx:1683-1691`).
                PermissionToolCard(request: request, pendingAnswer: pendingAnswer, onAnswer: answer)
                    .padding(Space.md)
                    .background(Palette.panel, in: .rect(cornerRadius: Radius.lg))
                    .overlay {
                        RoundedRectangle(cornerRadius: Radius.lg).strokeBorder(Palette.cardBorder, lineWidth: 1)
                    }
            }
        }
        .transition(
            reduceMotion
                ? .opacity
                : .opacity.combined(with: .move(edge: .bottom)))
        .paseoFeedback(.selection, trigger: pendingAnswer) { _, new in new != nil }
        .paseoFeedback(.failure, trigger: responseError) { _, new in new != nil }
    }

    /// The chosen button carries the pending state; the rest dim and disable.
    ///
    /// The answer is awaited for the daemon's correlated `agent_permission_resolved` (15 s,
    /// matching upstream `respondToPermissionAndWait`). A confirm removes the request and the
    /// card disappears; a timeout re-arms every button and tells the user the answer did not
    /// land. Nothing reports a resolution here (D8): the parent renders the quiet line only
    /// after the daemon confirms.
    private func answer(
        _ key: PermissionAnswerKey, title: String, response: AgentPermissionResponse
    ) {
        guard !answering else { return }
        pendingAnswer = key
        responseError = nil
        let requestId = request.id
        let line = ResolutionLine.text(for: response, request: request)
        Task { @MainActor in
            let confirmed = await store.respond(to: requestId, with: response)
            guard confirmed else {
                responseError = Self.responseFailedText
                pendingAnswer = nil
                return
            }
            // The store drops a resolved request without remembering the answer, so the
            // quiet line is reported once, now that the daemon has confirmed it.
            onAnswered(AnsweredPermission(id: requestId, line: line))
        }
    }

    /// Upstream `message.question.responseFailed` (`packages/app/src/i18n/resources/en.ts`):
    /// the answer never reached the daemon. The card stays and invites a retry.
    private static let responseFailedText = "Could not send your response. Try again."
}
#endif
