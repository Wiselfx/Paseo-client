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
    /// The plan Markdown, from `planMarkdown(for:)`.
    let planText: String
    /// The chosen answer while the daemon confirms, by action identity.
    let pendingAnswer: PermissionAnswerKey?
    /// Reports the chosen answer to the parent, which sends it.
    let onAnswer: (PermissionAnswerKey, String, AgentPermissionResponse) -> Void

    private var answering: Bool { pendingAnswer != nil }

    /// Upstream `planMarkdown`: the daemon's `metadata.planText` first, then the raw
    /// `input.plan`. Nil when a plan request carries neither: upstream then shows the generic
    /// permission card instead of a `PlanCard` (`view.tsx:1683-1691`), and so does the caller.
    static func planMarkdown(for request: AgentPermissionRequest) -> String? {
        if let metadata = request.metadata, let text = metadata["planText"]?.stringValue,
           !text.isEmpty {
            return text
        }
        if let input = request.input, let text = input["plan"]?.stringValue,
           !text.isEmpty {
            return text
        }
        return nil
    }

    /// Upstream passes `request.description` to `PlanCard` unconditionally; the card renders
    /// it above the plan body whenever it is non-empty (`plan-card.tsx:76`).
    private var description: String? {
        guard let description = request.description, !description.isEmpty else { return nil }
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
                    // Upstream treats only `variant === "primary"` as primary, so an action
                    // without a variant is muted (`view.tsx:1657`).
                    variant: action.variant ?? .secondary,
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
        // Upstream sends "Denied by user" for every non-allow behavior, known or not
        // (`view.tsx:1606-1620`).
        case .deny, .unknown: .denying(selectedActionId: action.id, message: "Denied by user")
        }
    }

    var body: some View {
        PlanCard(
            title: String(localized: "Plan", bundle: #bundle), description: description,
            text: planText, outcome: .pending
        ) {
            // Upstream stacks its mobile actions and only wraps them on desktop
            // (`view.tsx:1833-1842`). Keep the familiar row when every title fits at the
            // current Dynamic Type size, and fall back to a column instead of truncating.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { buttons }
                VStack(spacing: 8) { buttons }
            }
        }
    }

    private var buttons: some View {
        ForEach(actionButtons) { spec in
            PermissionAnswerButton(
                title: spec.title, variant: spec.variant,
                isPending: pendingAnswer == .action(spec.id), answering: answering
            ) {
                onAnswer(.action(spec.id), spec.title, spec.response)
            }
        }
    }
}
#endif
