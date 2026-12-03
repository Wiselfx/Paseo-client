#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One row of the Schedules list: title, cadence and history, the state pill and the next run. It
/// pushes the detail page; the verbs live in its context menu and Delete also swipes. The page owns
/// the actions and passes them in, so the row only draws. `hostLabel` is non-nil only while the
/// list spans several daemons, where the row names its own (upstream `schedule-row.tsx`).
struct ScheduleListRow: View {
    let hostID: String
    let hostLabel: String?
    let summary: ScheduleSummary
    let knownAgentIds: Set<String>?
    let now: Date
    let onSetPaused: (Bool) -> Void
    let onRunNow: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @Environment(\.timeZone) private var timeZone
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The cadence words run the next-occurrence calendar math, so they are read once per body.
        let state = summary.state(now: now, knownAgentIds: knownAgentIds)
        let cadenceWords = summary.cadence.words(now: now, timeZone: timeZone)
        let metaLine = meta(cadenceWords: cadenceWords)
        // Identity reads first: the daemon, then the row's history line.
        let subtitle = hostLabel.map { "\($0) · \(metaLine)" } ?? metaLine
        let caption = nextCaption(state)
        NavigationLink(
            value: ClaudeSchedulesView.Route.detail(hostID: hostID, scheduleId: summary.id)
        ) {
            HStack(spacing: 0) {
                ListRow(title: title, subtitle: subtitle)
                    .lineLimit(3)
                VStack(alignment: .trailing, spacing: Space.xs) {
                    StatePill(state.label, tone: state.tone)
                        .contentTransition(.opacity)
                        .animation(
                            Motion.swap.resolved(reduceMotion: reduceMotion), value: state)
                    Text(caption)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.secondaryInk)
                }
                .padding(.trailing, Space.lg)
            }
        }
        .panelRow()
        .accessibilityLabel("Schedule \(title)")
        .accessibilityValue(
            hostLabel.map { "\($0), \(metaLine), \(caption)" }
                ?? "\(metaLine), \(caption)")
        .contextMenu {
            ScheduleRowMenu(
                summary: summary, onSetPaused: onSetPaused, onRunNow: onRunNow, onEdit: onEdit,
                onDelete: onDelete)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive, action: onDelete) {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    private var title: String {
        if let name = summary.name, !name.isEmpty { return name }
        let firstLine = summary.prompt.split(
            separator: "\n", maxSplits: 1, omittingEmptySubsequences: true
        ).first
        return firstLine.map(String.init) ?? "Untitled schedule"
    }

    /// The hint line, in upstream's order (`buildMeta` in
    /// packages/app/src/components/schedules/schedule-row.tsx): how often, when it was created,
    /// when it last ran. `Never run` stands in for a schedule with no run yet, and the next run
    /// stays in the trailing caption where this row has always shown it. The list's `now` ticks the
    /// ages with everything else on the row.
    private func meta(cadenceWords: String) -> String {
        let lastRun = summary.lastRunAt.map { "Last run \(scheduleTimeAgo($0, now: now))" }
            ?? "Never run"
        return [
            cadenceWords,
            "Created \(scheduleTimeAgo(summary.createdAt, now: now))",
            lastRun,
        ].joined(separator: " · ")
    }

    private func nextCaption(_ state: ScheduleState) -> String {
        switch state {
        case .paused: return "Paused"
        case .expired, .finished: return "No upcoming run"
        default: return scheduleNextRun(summary.nextRunAt)
        }
    }
}

/// Upstream's `formatTimeAgo` (`describeAge` in packages/app/src/utils/time.ts): `just now` for the
/// whole first minute, because a seconds label would only be true for one tick, then `5m ago`,
/// `2h ago`, `3d ago`, and the calendar date once a week has passed, where an elapsed count stops
/// being useful. The ages are computed from the row's `now`, not the wall clock, so they stay in
/// step with the list's 5 s tick and with previews.
private func scheduleTimeAgo(_ iso: String, now: Date) -> String {
    guard let date = PaseoDate.parse(iso) else { return "—" }
    let elapsed = now.timeIntervalSince(date)
    if elapsed < 60 { return "just now" }
    if elapsed < 3_600 { return "\(Int(elapsed / 60))m ago" }
    if elapsed < 86_400 { return "\(Int(elapsed / 3_600))h ago" }
    if elapsed < 604_800 { return "\(Int(elapsed / 86_400))d ago" }
    return date.formatted(.dateTime.month(.abbreviated).day())
}
#endif
