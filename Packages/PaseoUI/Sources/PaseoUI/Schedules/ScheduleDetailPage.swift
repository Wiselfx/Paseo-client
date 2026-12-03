#if canImport(UIKit)
import PaseoStore
import SwiftUI

// MARK: - Detail page

/// One schedule: its prompt, target, recent runs and the verbs for it. Pushed from the list, so
/// back is native; Delete pops back to the list when it succeeds. While a run is in flight the
/// page polls every 5 s so its status and duration stay live; an idle page costs nothing.
struct ScheduleDetailPage: View {
    let session: HostSession
    let scheduleId: String
    /// Routes the detail page's Edit link back to the daemon that owns the schedule.
    let hostID: String
    /// Opens the editor sheet above this page.
    let onEdit: (ClaudeSchedulesView.EditorSeed) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @State private var hasInspected = false

    /// Restarts the poll when the app's phase or the run-in-flight flag changes.
    private struct PollKey: Equatable {
        let active: Bool
        let running: Bool
    }

    private var schedules: SchedulesStore { session.schedules }
    private var stored: StoredSchedule? {
        schedules.selected?.id == scheduleId ? schedules.selected : nil
    }
    private var summary: ScheduleSummary? { stored?.summary ?? schedules.schedule(id: scheduleId) }
    private var knownAgentIds: Set<String>? { session.knownAgentIdsIncludingArchived }
    private var state: ScheduleState? {
        summary?.state(now: .now, knownAgentIds: knownAgentIds)
    }
    private var anyRunRunning: Bool {
        stored?.runs.contains {
            if case .running = $0.status { return true }
            return false
        } ?? false
    }
    private var pollKey: PollKey {
        PollKey(active: scenePhase == .active, running: anyRunRunning)
    }

    var body: some View {
        Group {
            if let summary {
                detail(summary)
            } else {
                LoadingState()
            }
        }
        .inlinePageTitle(summary.map(titleString) ?? "Schedule")
        .task(id: pollKey) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await reload()
                // Keep polling only while a run is in flight; an idle run history does not change.
                guard anyRunRunning else { break }
                try? await Task.sleep(for: .seconds(5))
            }
        }
        .refreshable { await reload() }
    }

    private func reload() async {
        _ = await schedules.inspect(scheduleId)
        hasInspected = true
        // An agent target resolves against the archive-inclusive history too; load it once so an
        // archived target reads as archived, not deleted.
        if let target = summary?.target, case .agent = target,
            session.agentLifecycle.phase == .idle
        {
            await session.agentLifecycle.load()
        }
    }

    private func detail(_ summary: ScheduleSummary) -> some View {
        PageList {
            Section {
                ScheduleHero(summary: summary, title: titleString(summary), state: state)
                    .panelRow(Palette.background)
            }
            Section {
                Text(summary.prompt)
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(Space.lg)
                    .textSelection(.enabled)
                    .panelRow()
            } header: {
                Text("Prompt")
            }
            Section {
                ScheduleTargetRows(session: session, summary: summary)
            } header: {
                Text("Target")
            }
            Section {
                ScheduleRunsSection(runs: stored?.runs ?? [], hasInspected: hasInspected)
            } header: {
                Text("Recent runs")
            }
            Section {
                ScheduleActionRows(
                    hostID: hostID, session: session, scheduleId: scheduleId, summary: summary,
                    stored: stored, onEdit: onEdit)
            } header: {
                Text("Actions")
            }
        }
    }

    private func titleString(_ summary: ScheduleSummary) -> String {
        if let name = summary.name, !name.isEmpty { return name }
        let firstLine = summary.prompt.split(
            separator: "\n", maxSplits: 1, omittingEmptySubsequences: true
        ).first
        return firstLine.map(String.init) ?? "Schedule"
    }
}
#endif
