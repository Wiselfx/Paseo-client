#if canImport(UIKit)
import Charts
import PaseoStore
import SwiftUI

/// Usage, in two layers: a calm overview on top (DSH home figures, rolled up from the agent
/// list's `lastUsage` — see `UsageOverviewBuilder`), then every account the host reports
/// quota windows for, with pull to refresh re-asking the host (`forceRefresh`).
struct ClaudeUsageReportsSheet: View {
    let session: HostSession

    /// The figures, computed once when the sheet appears and never in `body` (H4, R-1): rolling
    /// the agent list up parses a date and walks a model map per agent, and the sheet stays on
    /// screen while agents stream. The sheet owns this view's identity, so one value per open is
    /// right: it is a this-launch rollup, and pull to refresh re-asks the host, not the rollup.
    @State private var overview: UsageOverview?
    /// The device's usage preferences, shared with the sidebar summary and Settings → Host →
    /// Usage: the card order, which accounts are on, and which windows are pinned.
    @State private var preferences = UsagePreferencesStore.shared
    /// The same switch Settings → Sidebar owns. Window rows pin only while the summary is on.
    @AppStorage(SidebarNavKeys.showUsage) private var showInSidebar = false

    var body: some View {
        let reports = session.hostUsage.reports
        let shown = preferences.reportsOn(reports)
        SheetScaffold("Usage", detents: .large) {
            Group {
                if reports.isEmpty && (overview?.sessions ?? 0) == 0 {
                    emptyState
                } else {
                    List {
                        if let overview {
                            overviewCard(overview)
                                .listRowSeparator(.hidden)
                                .listRowBackground(Color.clear)
                                .listRowInsets(
                                    EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        }
                        if !session.hostUsage.usageEnabled {
                            InlineBanner(
                                .info, title: "Usage tracking is off",
                                message: "Turn it on in Settings → Host → Usage."
                            )
                            .panelRow(Palette.background)
                        }
                        if shown.isEmpty, !reports.isEmpty {
                            InlineBanner(
                                .info, title: "All usage accounts are turned off",
                                message: "Turn one back on in Usage settings."
                            )
                            .panelRow(Palette.background)
                        }
                        ForEach(shown) { report in
                            UsageReportCard(
                                report: report,
                                displayAs: preferences.preferences.displayAs,
                                pinnedWindowIds: preferences.pinnedWindowIds(
                                    sourceId: report.sourceId, reports: reports),
                                pinnable: showInSidebar,
                                onTogglePin: { windowId in
                                    preferences.togglePin(
                                        UsagePin(
                                            sourceId: report.sourceId, windowId: windowId),
                                        reports: reports)
                                },
                                // A manual source is fetched only when the user asks.
                                onRefresh: report.refresh == .manual
                                    ? {
                                        Task {
                                            _ = await session.hostUsage.load(
                                                forceRefresh: true, reportIds: [report.id])
                                        }
                                    }
                                    : nil,
                                isRefreshing: report.refresh == .manual
                                    && session.hostUsage.isRefreshing(reportId: report.id)
                            )
                            .listRowSeparator(.hidden)
                            .listRowBackground(Color.clear)
                            .listRowInsets(
                                EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
                        }
                    }
                    .listStyle(.plain)
                    .refreshable { await refresh() }
                }
            }
            .scrollIndicators(.hidden)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    usageOptionsMenu
                }
            }
        }
        .task {
            // Before the load's round trip finishes, so the first frame that draws the list
            // already has the overview card: no second layout of the sheet.
            if overview == nil {
                overview = UsageOverviewBuilder.compute(agents: session.agents)
            }
            if case .idle = session.hostUsage.phase {
                _ = await session.hostUsage.load(forceRefresh: false)
            }
        }
    }

    // MARK: Empty / loading states

    @ViewBuilder private var emptyState: some View {
        if !session.hostUsage.usageEnabled {
            // The daemon's own policy is off, so there is nothing to load and no error
            // (Upstream: `usage-section.tsx:41-51`, the off view).
            EmptyState(
                title: "Usage tracking is off",
                message: "Turn it on in Settings → Host → Usage.")
        } else {
            switch session.hostUsage.phase {
            case .loading, .idle:
                // Upstream `providerUsage.loading` (en.ts:2248).
                LoadingState("Loading usage...")
            case .failed(let message):
                EmptyState(
                    // Upstream `providerUsage.errorTitle` and `retry` (en.ts:2250-2253).
                    title: "Unable to load usage",
                    message: message,
                    // The list — and its pull to refresh — is not drawn in this state, so this is
                    // the only way back.
                    action: (title: "Try again", run: { Task { await refresh() } })
                )
                .padding(24)
            case .ready:
                // Upstream `providerUsage.empty` (en.ts:2251).
                EmptyState(title: "No usage data")
            }
        }
    }

    // MARK: Overview (DSH home figures)

    /// The six stat cells, the 14-day token chart and the per-model split, from the agent
    /// list's `lastUsage` (DSH's session-list fallback). A figure no source can answer is a
    /// dash, not a zero. Takes the rollup as a value: only `body` decides when it is computed.
    private func overviewCard(_ overview: UsageOverview) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Overview")
                .font(.paseo(.callout, weight: .semibold))
                .foregroundStyle(Palette.ink)
            LazyVGrid(
                columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())],
                spacing: 12
            ) {
                statCell(label: "Sessions", value: "\(overview.sessions)")
                statCell(label: "Messages", value: "—")
                statCell(label: "Total tokens", value: Self.compactTokens(overview.tokens))
                statCell(label: "Active days", value: "\(overview.activeDays)")
                statCell(label: "Peak hour", value: overview.peakHourLabel ?? "—")
                statCell(label: "Favorite model", value: overview.favoriteModel ?? "—")
            }
            if overview.tokens > 0 {
                Text("Tokens by day")
                    .font(.paseo(.footnote, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                Chart(overview.days, id: \.date) { day in
                    BarMark(
                        x: .value("Day", day.date, unit: .day),
                        y: .value("Tokens", day.tokens))
                        .foregroundStyle(Palette.ink.opacity(0.85))
                }
                .chartXAxis { AxisMarks(values: .stride(by: .day, count: 7)) { _ in
                    AxisGridLine()
                    AxisValueLabel(format: .dateTime.month())
                } }
                .frame(height: 110)
                .accessibilityLabel("Tokens by day, last 14 days")
                .accessibilityValue(Self.compactTokens(overview.tokens) + " tokens total")
                if !overview.models.isEmpty {
                    Text("Tokens by model")
                        .font(.paseo(.footnote, weight: .medium))
                        .foregroundStyle(Palette.secondaryInk)
                    Chart(overview.models.prefix(6), id: \.model) { model in
                        BarMark(
                            x: .value("Model", model.model),
                            y: .value("Tokens", model.tokens))
                            .foregroundStyle(Palette.ink.opacity(0.85))
                    }
                    .frame(height: 110)
                    .accessibilityLabel("Tokens by model")
                    .accessibilityValue(Self.compactTokens(overview.tokens) + " tokens total")
                }
                if let fun = UsageBooks.funLine(forTokens: overview.tokens) {
                    Text(fun)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                }
            } else {
                Text("No usage yet.")
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
            }
        }
        .padding(16)
        .background(Palette.panel, in: .rect(cornerRadius: Radius.lg))
    }

    private func statCell(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.paseo(.caption2))
                .foregroundStyle(Palette.secondaryInk)
            Text(value)
                .monospacedDigit()
                .font(.paseo(.headline))
                .foregroundStyle(Palette.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }

    static func compactTokens(_ value: Int) -> String {
        if value >= 1_000_000 { return Self.oneDecimal(Double(value) / 1_000_000) + "M" }
        if value >= 1_000 { return Self.oneDecimal(Double(value) / 1_000) + "k" }
        return "\(value)"
    }

    private static func oneDecimal(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).grouping(.never))
    }

    // MARK: Options

    /// The shared usage preferences, in the sheet's title row: how percentages read, whether the
    /// sidebar summary is on, and which accounts are shown. Mirrors upstream's Usage options
    /// surface (`packages/app/src/usage/options.tsx`), with the account switches that live in
    /// Settings → Host → Usage in this app.
    private var usageOptionsMenu: some View {
        Menu {
            Picker("Display as", selection: displayAsBinding) {
                Text("Used").tag(UsageDisplayAs.used)
                Text("Remaining").tag(UsageDisplayAs.remaining)
            }
            Toggle("Show in sidebar", isOn: $showInSidebar)
            let arranged = preferences.arranged(session.hostUsage.reports)
            if !arranged.isEmpty {
                Section("Accounts") {
                    ForEach(arranged) { report in
                        // The host's hint, not the user's choice: upstream's "Provider inactive"
                        // sublabel on the Sources list (`options.tsx` `UsageSourceMenuItem`).
                        let inactive =
                            !preferences.isCardOn(report) && report.defaultEnabled == false
                        Toggle(isOn: cardBinding(report)) {
                            Text(
                                inactive
                                    ? "\(UsageFormat.accountName(report)) · Provider inactive"
                                    : UsageFormat.accountName(report))
                        }
                    }
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
        }
        .accessibilityLabel("Usage settings")
        .accessibilityIdentifier("usage.options")
    }

    private var displayAsBinding: Binding<UsageDisplayAs> {
        Binding(
            get: { preferences.preferences.displayAs },
            set: { value in
                Haptics.selection()
                preferences.setDisplayAs(value)
            })
    }

    private func cardBinding(_ report: UsageReportEntry) -> Binding<Bool> {
        Binding(
            get: { preferences.isCardOn(report) },
            set: { on in
                Haptics.selection()
                preferences.setCardOn(report.id, on: on)
            })
    }

    private func refresh() async {
        _ = await session.hostUsage.load(forceRefresh: true)
    }

    static func compact(_ value: Double) -> String {
        PaseoFormat.compact(value)
    }
}
#endif
