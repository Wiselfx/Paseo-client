#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI
import UIKit

/// A proposed plan awaiting approval: the Markdown body under a disclosure, and the daemon's
/// answer buttons. The parent owns the pending state.
///
/// Ported from `PermissionRequestCard` (`app/src/agent-stream/view.tsx:1498-1700`) and
/// `PlanCard` (`app/src/components/plan-card.tsx`).
struct PermissionPlanCard: View {
    let request: AgentPermissionRequest
    /// The chosen button's title while the daemon confirms.
    let pendingTitle: String?
    /// Reports the chosen answer to the parent, which sends it.
    let onAnswer: (String, AgentPermissionResponse) -> Void

    private var answering: Bool { pendingTitle != nil }

    /// Upstream `planMarkdown`: the daemon's `metadata.planText` first, then the raw
    /// `input.plan`. A request that carries neither still reads as a plan.
    private var planText: String {
        if let metadata = request.metadata, let text = metadata["planText"]?.stringValue,
           !text.isEmpty {
            return text
        }
        if let input = request.input, let text = input["plan"]?.stringValue,
           !text.isEmpty {
            return text
        }
        if let description = request.description, !description.isEmpty { return description }
        return String(localized: "The agent proposed a plan.", bundle: #bundle)
    }

    /// The description rides above the plan unless it is the only text there is.
    private var description: String? {
        guard let description = request.description, !description.isEmpty,
              description != planText
        else { return nil }
        return description
    }

    private struct ActionSpec: Identifiable {
        /// The daemon's action id; fixed ids for the default pair. Titles can repeat, ids cannot.
        let id: String
        var title: String
        var variant: AgentPermissionAction.Variant
        var response: AgentPermissionResponse
    }

    /// Upstream `resolvedActions` (`view.tsx:1521-1543`): the daemon's buttons when it names any,
    /// otherwise Deny and, for a plan, Implement.
    private var actionButtons: [ActionSpec] {
        if let actions = request.actions, !actions.isEmpty {
            return actions.map { action in
                ActionSpec(
                    id: action.id,
                    title: action.label,
                    variant: action.variant ?? (action.behavior == .deny ? .secondary : .primary),
                    response: response(for: action))
            }
        }
        return [
            ActionSpec(
                id: "reject", title: String(localized: "Deny", bundle: #bundle),
                variant: .danger,
                response: .denying(selectedActionId: "reject", message: "Denied by user")),
            ActionSpec(
                id: "accept", title: String(localized: "Implement", bundle: #bundle),
                variant: .primary,
                response: .allowing(selectedActionId: "accept")),
        ]
    }

    /// Upstream `handleActionPress`: a denial carries the message the daemon records; an allow
    /// names the action it chose.
    private func response(for action: AgentPermissionAction) -> AgentPermissionResponse {
        switch action.behavior {
        case .allow: .allowing(selectedActionId: action.id)
        case .deny: .denying(selectedActionId: action.id, message: "Denied by user")
        case .unknown: .denying(selectedActionId: action.id)
        }
    }

    var body: some View {
        PlanCard(
            title: String(localized: "Plan", bundle: #bundle), description: description,
            text: planText, outcome: .pending
        ) {
            HStack(spacing: 8) {
                ForEach(actionButtons) { spec in
                    PermissionAnswerButton(
                        title: spec.title, variant: spec.variant,
                        isPending: pendingTitle == spec.title, answering: answering
                    ) {
                        onAnswer(spec.title, spec.response)
                    }
                }
            }
        }
    }
}
#endif
