#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → Host → Usage: the host's daemon policy, the device's usage display choices, and one
/// card per account the host reports quota windows for.
///
/// The same device preferences drive the sidebar summary and the Usage sheet, so an account
/// turned off or a window pinned here is already in effect when either draws
/// (Upstream: `packages/app/src/screens/settings/host-page.tsx:358-372` `HostUsagePage`,
/// `packages/app/src/usage/usage-section.tsx`, `options.tsx`).
struct UsagePage: View {
    let session: HostSession

    /// The shared device preferences. A class, so a change made in the sheet is seen here.
    @State private var preferences = UsagePreferencesStore.shared
    /// The same switch Settings → Sidebar owns, and the gate on the sidebar summary.
    @AppStorage(SidebarNavKeys.showUsage) private var showInSidebar = false

    private var hostUsage: HostUsageStore { session.hostUsage }
    private var hostSettings: HostSettingsStore { session.hostSettings }

    var body: some View {
        PageList {
            if let saveError = hostSettings.error {
                Section {
                    InlineBanner(.failure, title: saveError)
                        .panelRow(Palette.background)
                }
            }
            usageTrackingSection
            displaySection
            // While the host's policy is off it collects nothing, so neither accounts nor reports
            // are drawn even if a previous load left them behind (`HostUsageStore` clears them).
            if hostUsage.reports.isEmpty || !hostUsage.usageEnabled {
                stateSection
            } else {
                accountsSection
                if preferences.reportsOn(hostUsage.reports).isEmpty {
                    emptyReportsSection
                } else {
                    reportsSection
                }
                if hostUsage.error != nil {
                    refreshErrorSection
                }
            }
        }
        .inlinePageTitle("Usage")
        .refreshable { _ = await hostUsage.load(forceRefresh: true) }
        .task { await loadIfIdle() }
    }

    // MARK: - Daemon policy

    /// `usage.enabled` on the daemon. Upstream shows the same policy as a Turn on button when the
    /// usage view is off (`usage-section.tsx:41-51`); here the toggle is the direct control.
    private var usageTrackingSection: some View {
        Section {
            ListRow(
                title: "Usage tracking",
                subtitle: "The host collects plan usage from its providers",
                accessory: ListRow.Accessory.toggle(usageTrackingBinding()))
                .panelRow()
                .disabled(hostSettings.isSaving || hostSettings.config == nil)
                .accessibilityIdentifier("settings.config.Usage tracking")
        } header: {
            Text("Host")
        } footer: {
            Text(
                "When off, the host does not collect usage and neither the sidebar summary nor this page has anything to show."
            )
        }
    }

    // MARK: - Display

    private var displaySection: some View {
        Section {
            HStack(spacing: Space.md) {
                Text("Display as")
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                Spacer(minLength: Space.sm)
                Picker("Display as", selection: displayAsBinding) {
                    Text("Used").tag(UsageDisplayAs.used)
                    Text("Remaining").tag(UsageDisplayAs.remaining)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 220)
                .accessibilityIdentifier("settings.usage.displayAs")
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: 44)
            .panelRow()
            ListRow(
                title: "Show in sidebar",
                subtitle: "Draw the pinned windows under the sidebar rows",
                accessory: ListRow.Accessory.toggle($showInSidebar))
                .panelRow()
                .accessibilityIdentifier("settings.usage.showInSidebar")
        } header: {
            Text("Display")
        } footer: {
            Text(
                "Percentages can read as the share used or the share left. Pinned windows appear in the sidebar summary while it is shown."
            )
        }
    }

    // MARK: - Accounts

    private var accountsSection: some View {
        let arranged = preferences.arranged(hostUsage.reports)
        return Section {
            ForEach(arranged) { report in
                UsageAccountRow(
                    title: UsageFormat.accountName(report),
                    isFirst: report.id == arranged.first?.id,
                    isLast: report.id == arranged.last?.id,
                    // Upstream `options.tsx` `UsageSourceMenuItem`: the inactive sublabel shows
                    // only while the card is off and the host's hint, not the user, turned it off.
                    isInactive: !preferences.isCardOn(report) && report.defaultEnabled == false,
                    isOn: cardBinding(report),
                    onMove: { offset in move(report, by: offset, in: arranged) },
                    identifier: report.id)
                    .panelRow()
            }
        } header: {
            Text("Accounts")
        } footer: {
            Text(
                "Turn an account off to hide its card and its windows from the sidebar. Move an account up or down to change the card order."
            )
        }
    }

    private var reportsSection: some View {
        let shown = preferences.reportsOn(hostUsage.reports)
        return Section {
            ForEach(shown) { report in
                UsageReportCard(
                    report: report,
                    displayAs: preferences.preferences.displayAs,
                    pinnedWindowIds: preferences.pinnedWindowIds(
                        sourceId: report.sourceId, reports: hostUsage.reports),
                    pinnable: showInSidebar,
                    onTogglePin: { windowId in
                        preferences.togglePin(
                            UsagePin(sourceId: report.sourceId, windowId: windowId),
                            reports: hostUsage.reports)
                    },
                    // A manual source is fetched only when the user asks (cfa4536358).
                    onRefresh: report.refresh == .manual
                        ? {
                            Task {
                                _ = await hostUsage.load(
                                    forceRefresh: true, reportIds: [report.id])
                            }
                        }
                        : nil,
                    isRefreshing: report.refresh == .manual
                        && hostUsage.isRefreshing(reportId: report.id))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .listRowInsets(
                        EdgeInsets(top: 6, leading: 16, bottom: 6, trailing: 16))
            }
        } header: {
            Text("Reports")
        }
    }

    // MARK: - States

    private var emptyReportsSection: some View {
        Section {
            InlineBanner(
                .info, title: "All usage accounts are turned off",
                message: "Turn one on above to see its card and its windows."
            )
            .panelRow(Palette.background)
        }
    }

    private var stateSection: some View {
        Section {
            switch hostUsage.phase {
            case .idle, .loading:
                LoadingState("Loading usage...")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, Space.xl)
                    .panelRow(Palette.background)
            case .failed(let message):
                if hostUsage.usageEnabled {
                    InlineBanner(
                        .failure, title: "Unable to load usage", message: message,
                        action: ("Try again", retry))
                        .panelRow(Palette.background)
                } else {
                    // `HostUsageStore` reports the daemon's off policy through the failure phase.
                    // It is not a load failure, and the switch above is the way back
                    // (Upstream: `usage-section.tsx:41-51`, the off view).
                    InlineBanner(
                        .info, title: "Usage tracking is off",
                        message: "Turn it on above to collect usage from this host.")
                        .panelRow(Palette.background)
                }
            case .ready:
                InlineBanner(
                    .info, title: "No usage data",
                    message: "This host's providers reported no quota windows.")
                    .panelRow(Palette.background)
            }
        }
    }

    private var refreshErrorSection: some View {
        Section {
            if let error = hostUsage.error {
                InlineBanner(
                    .failure, title: "Usage refresh failed", message: error,
                    action: ("Try again", retry))
                    .panelRow(Palette.background)
            }
        }
    }

    // MARK: - Actions

    private func loadIfIdle() async {
        guard case .idle = hostUsage.phase else { return }
        _ = await hostUsage.load(forceRefresh: false)
    }

    private func retry() {
        Task { _ = await hostUsage.load(forceRefresh: true) }
    }

    private func move(_ report: UsageReportEntry, by offset: Int, in arranged: [UsageReportEntry]) {
        guard let from = arranged.firstIndex(where: { $0.id == report.id }) else { return }
        let to = from + offset
        guard arranged.indices.contains(to) else { return }
        var ids = arranged.map(\.id)
        ids.swapAt(from, to)
        Haptics.selection()
        preferences.arrangeCards(moved: report.id, after: ids)
    }

    // MARK: - Bindings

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

    private func usageTrackingBinding() -> Binding<Bool> {
        Binding(
            // The daemon fails open: an absent `usage` block means on, only an explicit `false`
            // is off (Upstream: `setting.ts:20` `enabled: !supported || (config !== null &&
            // config.usage?.enabled !== false)`). The switch is disabled until the config loads.
            get: { hostSettings.config.map { $0.usage?.enabled != false } ?? false },
            set: { on in
                Haptics.selection()
                var patch = DaemonConfigPatch()
                patch.usage = .init(enabled: on)
                Task {
                    // A rejected patch must not reload usage as if it had applied; the banner
                    // above shows `hostSettings.error` instead.
                    if await hostSettings.save(patch) {
                        _ = await hostUsage.load(forceRefresh: true)
                    }
                }
            })
    }
}
#endif
