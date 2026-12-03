#if canImport(UIKit)
import PaseoStore
import SwiftUI

// MARK: - TurnTodoCard (Phase C §9.2)

// NOTE: The todo/plan tool calls of a turn become one state, replaced in place as
// updates arrive (`Turn.state`). One card per turn: the latest snapshot while work
// runs (expanded), a one-line summary when everything is done. The list reuses
// `ClaudeTodoCard`; the plan renders through `PlanCard` with its history outcome.

/// One turn's todo/plan state. Values only (R-2): no closures, interaction state is
/// not part of identity.
struct TurnTodoCard: View, Equatable {
    let state: TurnTodoState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The person's own choice; until they make one, the card follows the work: open while the
    /// list is still running, collapsed once it completes.
    @State private var userExpanded: Bool? = nil

    init(state: TurnTodoState) {
        self.state = state
    }

    private var expanded: Bool { userExpanded ?? !state.isComplete }

    /// Compared for `==`; interaction state is not part of identity (the TurnRow
    /// pattern: the row's inputs decide re-renders, not its disclosure).
    nonisolated static func == (lhs: TurnTodoCard, rhs: TurnTodoCard) -> Bool {
        lhs.state == rhs.state
    }

    private var doneCount: Int { state.todos?.count { $0.isCompleted } ?? 0 }
    private var totalCount: Int { state.todos?.count ?? 0 }

    private var summaryText: String {
        if state.todos == nil { return "Plan" }
        // Inflected by the system ("1 task done"); kept a `String` because the accessibility label
        // reads it too.
        if state.isComplete {
            return String(
                AttributedString(
                    localized: "^[\(totalCount) task](inflect: true) done", bundle: #bundle
                ).characters)
        }
        return String(
            AttributedString(
                localized: "\(doneCount) of ^[\(totalCount) task](inflect: true)", bundle: #bundle
            ).characters)
    }

    var body: some View {
        Group {
            if expanded {
                expandedCard
            } else {
                Button {
                    withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
                        userExpanded = true
                    }
                } label: {
                    PaseoCard(content:
                        HStack(spacing: Space.sm) {
                            Image(
                                systemName: state.isComplete
                                    ? "checkmark.circle.fill" : "circle.dotted"
                            )
                            .font(.glyph(.regular, weight: .medium))
                            .foregroundStyle(
                                state.isComplete ? Palette.successInk : Palette.secondaryInk)
                            .accessibilityHidden(true)
                            Text(summaryText)
                                .font(.paseo(.callout))
                                .foregroundStyle(Palette.ink)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "chevron.down")
                                .font(.glyph(.small, weight: .semibold))
                                .foregroundStyle(Palette.secondaryInk)
                                .accessibilityHidden(true)
                        }
                        .frame(minHeight: Metrics.hitSize)
                        .contentShape(.rect))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(summaryText)
                .accessibilityHint("Expands the task list")
            }
        }
        .paseoFeedback(.selection, trigger: expanded)
    }

    private var expandedCard: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if let todos = state.todos {
                ClaudeTodoCard(list: TimelineItem.TodoList(items: todos))
            }
            if let plan = state.plan {
                PlanCard(text: plan, outcome: state.planOutcome)
            }
            Button {
                withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
                    userExpanded = false
                }
            } label: {
                Text("Show less")
                    .font(.paseo(.caption, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(maxWidth: .infinity, minHeight: Metrics.hitSize, alignment: .center)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Collapse the task list")
        }
    }
}
#endif
