import Foundation
import Observation
import PaseoKit
import PaseoProtocol

// T16: provider plan usage reports ("account-level quotas") and how the host sees them.
// Source: `usage.list_reports.request` → one `usage.list_reports.update` per report, then
// `usage.list_reports.response`; older hosts without `features.usageSources` serve a five-minute
// cached `provider.usage.list.request/response` instead, which this store maps onto the same
// report entries. Gated on `features.usageSources || features.providerUsageList` (client:
// `supportsUsageReports`) and on the host's own `usage.enabled` policy (read fresh per load).

@MainActor @Observable
public final class HostUsageStore {
    public enum Phase: Sendable, Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    public private(set) var phase: Phase = .idle
    /// The host's usage reports. Each `usage.list_reports.update` is merged in as it arrives
    /// (`UsageModel.upsertReport`), and the correlated response settles the list
    /// (`UsageModel.settleReports`), so display order is stable and a newer copy of a report is
    /// never replaced by an older one.
    public private(set) var reports: [UsageReportEntry] = []
    /// What went wrong with the last load, if anything. Cleared on the next load.
    public private(set) var error: String?
    /// `features.usageSources === true || features.providerUsageList === true`. Set once per
    /// `server_info`.
    public private(set) var isSupported = false
    /// `config.usage.enabled` from the daemon's own policy, read fresh per load. `true` until
    /// the first load (and when the config cannot be read, which fails open).
    public private(set) var usageEnabled = true
    /// When the host last answered the usage question — a `.ready` load, or its own policy saying
    /// usage is off — nil until then. The sidebar uses it to throttle its drawer-open refresh
    /// (H4 §2). A failed load (transport, correlation, timeout) never moves it, so a failure is
    /// retried the next time the drawer opens.
    public private(set) var lastLoadedAt: Date?
    /// When a host-wide load last finished, successful or not. The poll schedule counts from here
    /// as well, so a failed request cannot produce a tight retry loop; upstream's
    /// `max(dataUpdatedAt, errorUpdatedAt)` (queries.ts `pollDelay`). A targeted card refresh does
    /// not move it: it must not postpone the poll that covers the other accounts.
    public private(set) var lastAttemptAt: Date?
    /// When the reports themselves last changed, or nil if none arrived. Pushed updates never
    /// move it: a push for one source must not postpone the poll of the others.
    public private(set) var reportsUpdatedAt: Date?
    /// `features.usageReportUpdates` (daemon v0.18.2). The store subscribes to
    /// `status.usage_report_changed` only when this is true.
    public private(set) var supportsReportPush = false

    /// The timestamp the poll schedule counts from: the latest of the reports' own update and the
    /// last finished attempt.
    public var lastPollUpdatedAt: Date? {
        switch (reportsUpdatedAt, lastAttemptAt) {
        case let (reports?, attempt?): return max(reports, attempt)
        case let (reports?, nil): return reports
        case let (nil, attempt?): return attempt
        default: return nil
        }
    }

    /// The shortest gap between two automatic loads. One value for every caller: a drawer open is
    /// a cheap question, but a host's plan quotas move in minutes, not seconds. Upstream's
    /// `staleTime` (queries.ts:38).
    public static let automaticRefreshInterval: TimeInterval = 60

    /// How often the summary re-asks while it is on screen and the app is visible. Upstream's
    /// `refetchInterval` while the sidebar item polls (queries.ts:39, 182-197).
    public static let automaticPollInterval: TimeInterval = 300

    /// How soon a failed report is asked for again (upstream `FAILED_REPORTS_REFETCH_INTERVAL_MS`,
    /// 82415b7c15). The daemon backs its own retries off from 30 s.
    public static let failedReportPollInterval: TimeInterval = 60

    /// The line the sidebar footer shows when the host advertises no usage support at all. One
    /// copy of the string: `load()` refuses with the same words.
    public static let unsupportedMessage = "This host does not report usage; update the host."

    /// True when an automatic load is worth doing: the host supports usage, none is in flight, and
    /// either the host has not answered yet or it answered at least `minimumInterval` ago. Callers
    /// gate on the user's own toggle; this store never decides to load on its own.
    public func needsAutomaticLoad(
        now: Date = Date(),
        minimumInterval: TimeInterval = HostUsageStore.automaticRefreshInterval
    ) -> Bool {
        guard isSupported, phase != .loading else { return false }
        guard let lastLoadedAt else { return true }
        return now.timeIntervalSince(lastLoadedAt) >= minimumInterval
    }

    private let client: any DaemonClient
    /// In-flight loads keyed by their `requestId`. A card's targeted refresh can overlap the
    /// host-wide poll, and each load must settle against the reports it asked for; one shared
    /// slot would drop the other load's streamed updates.
    private var pendingReports: [String: PendingLoad] = [:]
    /// Counts every load that starts. A load that saw another one start before it finished merges
    /// instead of settling, so it never drops the other load's accounts.
    private var loadCount = 0
    /// Targeted refreshes in flight per report. A card can ask again before the first request
    /// finishes, so a count rather than a flag decides when its Refresh re-enables.
    private var targetedRefreshCounts: [String: Int] = [:]

    private struct PendingLoad {
        var reports: [UsageReportEntry] = []
    }

    public init(client: any DaemonClient) {
        self.client = client
    }

    /// True while a targeted refresh for this report is in flight. A card disables its Refresh
    /// until the load it started finishes, so a double tap cannot queue the same request twice.
    public func isRefreshing(reportId: String) -> Bool {
        targetedRefreshCounts[reportId, default: 0] > 0
    }

    /// Loads the host's usage reports. On modern hosts the daemon streams one update per
    /// report followed by a correlated response; on legacy hosts it serves a cached per-provider
    /// snapshot, which is mapped onto the same entries. `reportIds` narrows a manual refresh to
    /// the cards that asked for it (upstream `UsageListReportsRequest.reportIds`). Returns true
    /// on success.
    @discardableResult
    public func load(forceRefresh: Bool = false, reportIds: [String]? = nil) async -> Bool {
        // A card's targeted refresh is not a host-wide question: it must not postpone the poll
        // that covers the other accounts. Every full load, including the host's policy saying
        // "usage is off" and the unsupported guard, is a finished attempt, so the poll schedule
        // always counts from here (upstream `max(dataUpdatedAt, errorUpdatedAt)`).
        let movesHostSchedule = reportIds == nil
        loadCount += 1
        let loadGeneration = loadCount
        if let reportIds {
            for id in reportIds { targetedRefreshCounts[id, default: 0] += 1 }
        }
        defer {
            if movesHostSchedule { lastAttemptAt = Date() }
            if let reportIds {
                for id in reportIds {
                    let remaining = (targetedRefreshCounts[id] ?? 1) - 1
                    if remaining > 0 {
                        targetedRefreshCounts[id] = remaining
                    } else {
                        targetedRefreshCounts[id] = nil
                    }
                }
            }
        }
        guard isSupported else {
            phase = .failed(Self.unsupportedMessage)
            return false
        }
        setPhase(.loading)
        if error != nil { error = nil }

        // The host owns its policy; ask the daemon what is enabled before asking for reports.
        if let config = try? await client.send(GetDaemonConfigRequest()).config {
            usageEnabled = config.usage?.enabled ?? true
            guard usageEnabled else {
                // The daemon collects nothing while the policy is off, so the reports the last
                // load left on screen are no longer a description of this host. Clearing them
                // keeps every surface (page, sheet and sidebar summary) from drawing stale
                // meters; turning the policy back on loads a fresh list.
                setReports([])
                phase = .failed("Usage is off on this host. Ask the daemon to turn it on.")
                // The host answered the question. The throttle applies, so opening the drawer does
                // not re-ask a policy that changes on the host's own schedule.
                if movesHostSchedule { lastLoadedAt = Date() }
                return false
            }
        } else {
            // Cannot read the config — try anyway and let the reports socket answer.
            usageEnabled = true
        }

        if isUsageSourcesModern {
            await streamReports(
                forceRefresh: forceRefresh, reportIds: reportIds,
                loadGeneration: loadGeneration)
        } else {
            await legacyReports()
        }
        if phase == .ready, movesHostSchedule { lastLoadedAt = Date() }
        return phase == .ready
    }

    private var isUsageSourcesModern = false

    /// The sidebar footer and the usage sheet read these; a write of the value already held would
    /// still re-evaluate them (an `@Observable` setter always notifies).
    private func setPhase(_ next: Phase) {
        if phase != next { phase = next }
    }

    private func setReports(_ next: [UsageReportEntry], movesPollSchedule: Bool = true) {
        guard reports != next else { return }
        reports = next
        if movesPollSchedule { reportsUpdatedAt = Date() }
    }

    /// One `usage.list_reports.update` from the daemon; only events for the in-flight request count.
    /// The report replaces its previous copy on screen immediately, in arrival order, so a slow
    /// source never holds back the others (Upstream: packages/app/src/usage/queries.ts:73-93,
    /// model.ts:68-78 `upsertReport`).
    internal func handle(messageType: String, raw: Data) {
        switch messageType {
        case "usage.list_reports.update":
            handleStreamedUpdate(raw)
        case "status":
            // A host that advertises `usageReportUpdates` updates a cached report on its own,
            // e.g. from a Claude or Codex rate-limit event (upstream 82415b7c15).
            guard
                let payload = try? JSONDecoder().decode(
                    SessionPayloadEnvelope<UsageReportChangedStatusPayload>.self, from: raw
                ).payload,
                payload.status == "usage_report_changed"
            else { return }
            applyPushed(payload.report)
        default:
            return
        }
    }

    private func handleStreamedUpdate(_ raw: Data) {
        guard
            let update = try? JSONDecoder().decode(
                SessionPayloadEnvelope<UsageListReportsUpdate>.self, from: raw).payload,
            var pending = pendingReports[update.requestId]
        else { return }
        // The streamed list is what the response settles against; the display is updated as it
        // arrives so a slow source never holds back the others. Each load accumulates under its
        // own request id, so a card refresh cannot steal a concurrently polling load's updates.
        pending.reports.append(update.report)
        pendingReports[update.requestId] = pending
        setReports(UsageModel.upsertReport(reports, update.report))
        // Upstream's view is ready as soon as it has data, while the request keeps streaming
        // (model.ts:131-133).
        if phase == .loading { setPhase(.ready) }
    }

    /// Replaces the shown copy of a report the host pushed. The poll schedule does not move: a
    /// push for one source must not postpone the next poll of the others (queries.ts `pollDelay`).
    internal func applyPushed(_ report: UsageReportEntry) {
        guard let next = UsageModel.applyPushedReport(reports, report) else { return }
        setReports(next, movesPollSchedule: false)
    }

    internal func update(serverInfo info: ServerInfo?) {
        guard let info else { return }
        isUsageSourcesModern = info.hasFeature("usageSources")
        isSupported = isUsageSourcesModern || info.hasFeature("providerUsageList")
        supportsReportPush = info.hasFeature("usageReportUpdates")
    }

    // MARK: Modern path

    private func streamReports(
        forceRefresh: Bool, reportIds: [String]?, loadGeneration: Int
    ) async {
        var request = UsageListReportsRequest()
        request.requestId = UUID().uuidString
        request.forceRefresh = forceRefresh
        request.reportIds = reportIds
        let requestId = request.requestId
        pendingReports[requestId] = PendingLoad()
        defer { pendingReports[requestId] = nil }

        do {
            let response = try await client.send(request)
            let finished = pendingReports[requestId]?.reports ?? []
            // The finished list is in fetch-completion order, which can change on every refresh;
            // settle keeps what is on screen in place, drops what the host no longer has, and
            // keeps whichever copy of a report was fetched later (model.ts:80-99).
            // A targeted Refresh streams only the reports it asked for, so it must merge into the
            // list rather than settle against it: settling would drop every other account. A
            // host-wide list is in fetch-completion order and settles as before.
            let overlappedAnotherLoad = loadCount != loadGeneration
            if reportIds != nil || overlappedAnotherLoad {
                // A targeted refresher (or a poll overlapping one) owns only the reports it
                // asked for; settling would drop the other load's accounts.
                var next = reports
                for report in finished { next = UsageModel.upsertReport(next, report) }
                setReports(next)
            } else {
                setReports(UsageModel.settleReports(shown: reports, finished: finished))
            }
            if let error = response.error {
                self.error = error
                // Data on screen wins over a failed request (model.ts:131-140).
                setPhase(reports.isEmpty ? .failed(error) : .ready)
                return
            }
            setPhase(.ready)
        } catch {
            fail(error)
        }
    }

    // MARK: Legacy path (provider.usage.list, pre-usageSources hosts)

    private func legacyReports() async {
        do {
            let response = try await client.send(ProviderUsageListRequest())
            setReports(response.providers.map { legacyEntry($0, fetchedAt: response.fetchedAt) })
            setPhase(.ready)
        } catch {
            fail(error)
        }
    }

    private func legacyEntry(_ provider: ProviderUsage, fetchedAt: String) -> UsageReportEntry {
        let report: UsageReport
        switch provider.status {
        case .available:
            report = .available(
                AvailableUsageReport(
                    planLabel: provider.planLabel,
                    windows: provider.windows,
                    balances: provider.balances,
                    details: provider.details))
        case .error:
            report = .failure(error: provider.error ?? "", retryAt: nil)
        case .unavailable, .unknown(_):
            report = .unavailable(problem: .noQuota(detail: provider.error ?? ""))
        }
        return UsageReportEntry(
            id: provider.providerId,
            accountLabel: nil,
            fetchedAt: provider.fetchedAt ?? fetchedAt,
            sourceId: provider.providerId,
            sourceLabel: provider.displayName,
            icon: nil,
            report: report)
    }

    /// One failure path for both transports. A cancellation is not a failure: the caller withdrew
    /// (the sidebar's `.task(id:)` was replaced, the sheet closed), so the store goes back to idle
    /// and the next trigger loads again instead of showing an error the user never caused.
    private func fail(_ error: Error) {
        if error is CancellationError || Task.isCancelled {
            phase = .idle
            return
        }
        let message = hostUsageErrorText(error)
        self.error = message
        // A report that already streamed in stays on screen: data on screen wins over a failed
        // request, as upstream's `resolveUsageView` orders them (model.ts:131-140).
        phase = reports.isEmpty ? .failed(message) : .ready
    }

    private func hostUsageErrorText(_ error: Error) -> String {
        switch error {
        case ConnectionError.disconnected: "Lost the connection to the daemon."
        case ConnectionError.timeout: "The daemon did not answer in time."
        case ConnectionError.protocolViolation(let message): "Unexpected reply from the daemon: \(message)"
        default: String(describing: error)
        }
    }
}
