#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The detail page's Actions rows: pause or resume, run now, edit, and Delete. One action may be
/// in flight at a time; while it is, its row shows a spinner and the rest dim and stop accepting
/// taps, so a second tap can never start a second run. Delete asks first, with the dialog attached
/// to its own button, and pops back to the list when it succeeds.
struct ScheduleActionRows: View {
    /// The daemon that owns the schedule; the editor seed carries it so Save stays host-scoped.
    let hostID: String
    let session: HostSession
    let scheduleId: String
    let summary: ScheduleSummary
    let stored: StoredSchedule?
    /// Opens the editor sheet above the detail page.
    let onEdit: (ClaudeSchedulesView.EditorSeed) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.toast) private var toast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var confirmDelete = false
    @State private var pending: PendingAction?

    private enum PendingAction: Equatable {
        case pauseToggle
        case runNow
        case delete
    }

    private var schedules: SchedulesStore { session.schedules }
    private var isPaused: Bool { summary.status == .paused }

    var body: some View {
        Group {
            ListRow(
                title: isPaused ? "Resume schedule" : "Pause schedule",
                accessory: pending == .pauseToggle
                    ? ListRow.Accessory.progress : ListRow.Accessory.none
            ) {
                guard begin(.pauseToggle) else { return }
                Haptics.selection()
                Task { await setPaused(paused: !isPaused) }
            }
            .panelRow()
            .opacity(dims(.pauseToggle) ? 0.4 : 1)
            .contentTransition(.opacity)
            .animation(Motion.swap.resolved(reduceMotion: reduceMotion), value: isPaused)

            if summary.target.newAgentConfig != nil {
                ListRow(
                    title: "Run now",
                    accessory: pending == .runNow
                        ? ListRow.Accessory.progress : ListRow.Accessory.none
                ) {
                    guard begin(.runNow) else { return }
                    Haptics.light()
                    Task { await runNow() }
                }
                .panelRow()
                .opacity(dims(.runNow) ? 0.4 : 1)
            }

            // The row holds its slot from the first frame: a missing full record shows progress
            // instead of no Edit row, so the block never grows under the person's finger.
            ListRow(
                title: "Edit schedule",
                accessory: stored == nil
                    ? ListRow.Accessory.progress : ListRow.Accessory.chevron
            ) {
                guard pending == nil, let stored else { return }
                onEdit(
                    ClaudeSchedulesView.EditorSeed(
                        hostID: hostID, stored: stored,
                        isHeartbeat: stored.summary.target.agentId != nil))
            }
            .panelRow()
            .disabled(pending != nil || stored == nil)
            .opacity(dims(nil) || stored == nil ? 0.4 : 1)

            Button(role: .destructive) {
                guard pending == nil else { return }
                confirmDelete = true
            } label: {
                Text("Delete schedule")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
            }
            .confirmationDialog(
                "Delete schedule?",
                isPresented: $confirmDelete,
                titleVisibility: .visible
            ) {
                Button("Delete", role: .destructive) {
                    guard begin(.delete) else { return }
                    Task { await delete() }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Runs that already started finish, but no new runs will be created.")
            }
            .panelRow()
            .disabled(pending != nil)
            .opacity(dims(.delete) ? 0.4 : 1)
        }
    }

    /// Claims the one in-flight slot; a second tap before the first completes does nothing.
    private func begin(_ action: PendingAction) -> Bool {
        guard pending == nil else { return false }
        pending = action
        return true
    }

    /// A row dims while a different action is in flight; the working row keeps its full strength
    /// so its spinner stays legible.
    private func dims(_ action: PendingAction?) -> Bool {
        guard let pending else { return false }
        return action != pending
    }

    private func setPaused(paused: Bool) async {
        defer { pending = nil }
        let ok = paused
            ? await schedules.pause(summary.id)
            : await schedules.resume(summary.id)
        if ok {
            toast?.show(paused ? "Paused" : "Resumed")
            _ = await schedules.inspect(scheduleId)
        } else {
            toast?.show(schedules.actionError ?? "Couldn't update the schedule.")
            Haptics.failure()
        }
    }

    private func runNow() async {
        defer { pending = nil }
        if await schedules.runOnce(summary.id) {
            toast?.show("Run started")
            _ = await schedules.inspect(scheduleId)
        } else {
            toast?.show(schedules.actionError ?? "Couldn't start a run.")
            Haptics.failure()
        }
    }

    private func delete() async {
        defer { pending = nil }
        if await schedules.delete(scheduleId) {
            toast?.show("Schedule deleted")
            dismiss()
        } else {
            toast?.show(schedules.actionError ?? "Couldn't delete the schedule.")
            Haptics.failure()
        }
    }
}
#endif
