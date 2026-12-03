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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var completed: Int { tasks.count { $0.isCompleted } }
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
                HStack(spacing: Space.sm) {
                    Image(systemName: allDone ? "checkmark.circle.fill" : "circle.dotted")
                        .font(.glyph(.small, weight: .medium))
                        .foregroundStyle(allDone ? Palette.successInk : Palette.secondaryInk)
                        .accessibilityHidden(true)
                    Text(label)
                        .lineLimit(1)
                        // The one numeric count that changes without typing (a task completes):
                        // roll the digits. Tabular digits hold the pill's width meanwhile.
                        .contentTransition(.numericText(value: Double(completed)))
                        .animation(
                            Motion.swap.resolved(reduceMotion: reduceMotion), value: completed)
                })
        }
        .buttonStyle(PaseoCardButtonStyle(reduceMotion: reduceMotion))
        .transition(.opacity)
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
            // Upstream's track panel clamps to 280–620 wide and 440 high
            // (`PANEL_MIN_WIDTH`/`PANEL_MAX_WIDTH`/`PANEL_MAX_HEIGHT` in `composer/tracks.tsx`);
            // without the height cap a long list makes a screen-tall iPad popover.
            .frame(minWidth: 280, idealWidth: 360, maxWidth: 620, maxHeight: 440)
            .presentationCompactAdaptation(.sheet)
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
    }
}
#endif
