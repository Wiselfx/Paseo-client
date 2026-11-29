#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The task-list track (`app/src/composer/task-list/index.tsx`): the agent's current task count
/// above the composer, opening the list. The tasks are the agent's latest snapshot
/// (`ConversationStore.currentTasks`), so the pill keeps the list after the turn that reported it,
/// unlike the per-turn card in the transcript.
struct AgentTaskTrackPill: View {
    let tasks: [TimelineItem.TodoList.Todo]

    @State private var showPanel = false

    private var completed: Int {
        tasks.count { $0.completed || $0.status == "completed" }
    }
    /// "3/7 tasks", the header's wording upstream (`message.todo.tasksProgress`).
    private var label: String {
        "\(PaseoFormat.integer(completed))/\(PaseoFormat.integer(tasks.count)) tasks"
    }
    private var allDone: Bool { completed == tasks.count }

    var body: some View {
        Button {
            showPanel = true
        } label: {
            ComposerTrackChip(content:
                HStack(spacing: 7) {
                    Image(systemName: allDone ? "checkmark.circle.fill" : "circle.dotted")
                        .font(.glyph(.small, weight: .medium))
                        .foregroundStyle(allDone ? Palette.successInk : Palette.secondaryInk)
                        .accessibilityHidden(true)
                    Text(label)
                        .lineLimit(1)
                    Image(systemName: "chevron.up")
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(Palette.tertiaryInk)
                        .accessibilityHidden(true)
                })
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("composer.tasks")
        .accessibilityLabel("Tasks: \(completed) of \(tasks.count) done")
        .accessibilityHint("Shows the task list")
        // Upstream parks a panel over the composer on wide layouts and a sheet on compact ones;
        // a popover adapts to a sheet here.
        .popover(isPresented: $showPanel) {
            ScrollView {
                ClaudeTodoCard(list: TimelineItem.TodoList(items: tasks))
                    .padding(Space.lg)
            }
            .presentationCompactAdaptation(.sheet)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}
#endif
