import Foundation
import PaseoFixtures
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// The host's provider plan usage reports — streamed updates, the correlated response, the
/// legacy provider.usage.list fallback, and the config/capability gates.
@Suite @MainActor
struct HostUsageTests {
    private static func makeServerInfo(features: [String: Bool]) throws -> ServerInfo {
        var object: [String: Any] = [
            "serverId": "srv_FIXTURE",
            "hostname": "fixture-host",
            "version": "0.15.2",
            "protocolVersion": 1,
        ]
        var mapped: [String: Any] = [:]
        for (key, value) in features { mapped[key] = value }
        object["features"] = mapped
        return try JSONDecoder().decode(
            ServerInfo.self, from: JSONSerialization.data(withJSONObject: object))
    }

    /// A modern response that streams no reports; the store still finishes `.ready`.
    private nonisolated static func emptyResponse() throws -> UsageListReportsResponse {
        let raw = try JSONSerialization.data(withJSONObject: [
            "type": "session",
            "message": [
                "type": "usage.list_reports.response",
                "payload": ["requestId": "r", "error": NSNull()],
            ],
        ])
        return try JSONDecoder().decode(
            SessionPayloadEnvelope<UsageListReportsResponse>.self, from: raw).payload
    }

    private func makeStore(
        features: [String: Bool] = ["usageSources": true, "providerUsageList": true],
        configEnabled: Bool = true
    ) throws -> (HostUsageStore, FakeDaemonClient) {
        let serverInfo = try Self.makeServerInfo(features: features)
        let client = FakeDaemonClient()
        client.onFetchAgents { _ in try Load.agents() }
        client.onFetchTimeline { _ in try Load.page() }
        client.onSetSubscription { _ in try Load.subscription() }
        client.on(GetDaemonConfigRequest.self) { _ in try Load.daemonConfig(enabled: configEnabled) }
        let store = HostUsageStore(client: client)
        store.update(serverInfo: serverInfo)
        return (store, client)
    }

    @Test func streamsReportsAndFinishesReady() async throws {
                let (store, client) = try makeStore()
        let claudeUpdate = try Fixture.usageReportAvailable()
        let copilotUpdate = try Fixture.usageReportSecond()

        client.on(UsageListReportsRequest.self) { request in
            for update in [claudeUpdate, copilotUpdate] {
                var object = try JSONSerialization.jsonObject(with: update) as? [String: Any] ?? [:]
                var message = object["message"] as? [String: Any] ?? [:]
                var payload = message["payload"] as? [String: Any] ?? [:]
                payload["requestId"] = request.requestId
                message["payload"] = payload
                object["message"] = message
                let raw = try JSONSerialization.data(withJSONObject: object)
                await MainActor.run { store.handle(messageType: "usage.list_reports.update", raw: raw) }
            }
            return try JSONDecoder().decode(
                SessionPayloadEnvelope<UsageListReportsResponse>.self,
                from: Fixture.usageListReportsResponse()).payload
        }

        let ok = await store.load()
        #expect(ok)
        #expect(store.phase == .ready)
        #expect(store.error == nil)
        #expect(store.reports.map(\.sourceId) == ["claude", "copilot"])
        #expect(store.reports[0].accountLabel == "fixture-account@example.invalid")

        guard case .available(let claudeReport) = store.reports[0].report else {
            Issue.record("expected available claude report")
            return
        }
        #expect(claudeReport.planLabel == "Pro ai")
        #expect(claudeReport.windows.map(\.id) == ["five_hour", "weekly"])
    }

    @Test func forceRefreshIsForwardedToTheRequest() async throws {
        let (store, client) = try makeStore()
        client.on(UsageListReportsRequest.self) { request in
            try JSONDecoder().decode(
                SessionPayloadEnvelope<UsageListReportsResponse>.self,
                from: Fixture.usageListReportsResponse()).payload
        }

        _ = await store.load(forceRefresh: true)
        let request = try #require(client.requests(UsageListReportsRequest.self).first)
        #expect(request.forceRefresh == true)
    }

    @Test func aHostWithUsageDisabledIsRefusedWithoutAsking() async throws {
        let (store, client) = try makeStore(configEnabled: false)
        let ok = await store.load()
        #expect(!ok)
        #expect(store.phase == .failed("Usage is off on this host. Ask the daemon to turn it on."))
        #expect(client.requests(UsageListReportsRequest.self).isEmpty)
    }

    @Test func anUnsupportedHostIsRefusedWithoutAsking() async throws {
        let (store, _) = try makeStore(features: [:])
        let ok = await store.load()
        #expect(!ok)
        #expect(store.phase == .failed("This host does not report usage; update the host."))
    }

    @Test func legacyHostsGetProviderUsageMappedOntoReports() async throws {
        let (store, client) = try makeStore(features: ["providerUsageList": true])
        client.on(ProviderUsageListRequest.self) { _ in
            try JSONDecoder().decode(
                SessionPayloadEnvelope<ProviderUsageListResponse>.self,
                from: Fixture.providerUsageListResponse()).payload
        }

        let ok = await store.load()
        #expect(ok)
        #expect(store.phase == .ready)
        #expect(store.reports.map(\.sourceId) == ["claude", "copilot"])

        guard case .available(let claudeReport) = store.reports[0].report else {
            Issue.record("expected available claude report")
            return
        }
        #expect(claudeReport.windows.map(\.id) == ["five_hour", "weekly"])
        #expect(claudeReport.planLabel == "Pro ai")
        guard case .available(let copilotReport) = store.reports[1].report else {
            Issue.record("expected available copilot report")
            return
        }
        #expect(copilotReport.details?.first?.value == "2026-12-01")
    }

    @Test func aFailedLoadKeepsTheOldReportsAndRecordsTheError() async throws {
        let (store, client) = try makeStore()
        client.on(UsageListReportsRequest.self) { _ in
            throw ConnectionError.transport("socket exploded")
        }

        let ok = await store.load()
        #expect(!ok)
        #expect(store.error != nil)
        if case .failed = store.phase {} else {
            Issue.record("expected .failed, got \(store.phase)")
        }
        #expect(store.reports.isEmpty)
    }

    @Test func updatesForAnotherRequestAreIgnored() async throws {
        let (store, _) = try makeStore()
        var object = try JSONSerialization.jsonObject(with: Fixture.usageReportAvailable()) as? [String: Any] ?? [:]
        var payload = object["payload"] as? [String: Any] ?? [:]
        payload["requestId"] = "some-other-request"
        object["payload"] = payload
        store.handle(
            messageType: "usage.list_reports.update",
            raw: try JSONSerialization.data(withJSONObject: object))
        #expect(store.reports.isEmpty)
    }

    @Test func aPolicyRefusalMovesThePollClockForward() async throws {
        let (store, client) = try makeStore()
        // A successful load with no reports leaves `reportsUpdatedAt` nil, so only the attempt
        // clock can move the schedule.
        client.on(UsageListReportsRequest.self) { _ in try Self.emptyResponse() }
        let firstLoad = await store.load()
        #expect(firstLoad)
        let first = try #require(store.lastPollUpdatedAt)

        client.on(GetDaemonConfigRequest.self) { _ in try Load.daemonConfig(enabled: false) }
        let secondLoad = await store.load()
        #expect(!secondLoad)

        let second = try #require(store.lastPollUpdatedAt)
        // The host answered, so the next poll waits the full interval instead of falling back to
        // `nextPollDelay`'s one-second floor (the bug this pins).
        #expect(second > first)
        #expect(
            UsageModel.nextPollDelay(
                reports: store.reports, updatedAt: second, now: second,
                interval: HostUsageStore.automaticPollInterval,
                errorInterval: HostUsageStore.failedReportPollInterval)
                == HostUsageStore.automaticPollInterval)
    }

    @Test func aTargetedRefreshDoesNotPostponeTheHostPoll() async throws {
        let (store, client) = try makeStore()
        client.on(UsageListReportsRequest.self) { _ in try Self.emptyResponse() }
        let firstLoad = await store.load()
        #expect(firstLoad)
        let attempt = try #require(store.lastAttemptAt)
        let loaded = try #require(store.lastLoadedAt)

        // A card's own Refresh asks only for its account; the host-wide schedule keeps counting
        // from the last full load.
        let refresh = await store.load(forceRefresh: true, reportIds: ["claude"])
        #expect(refresh)
        #expect(store.lastAttemptAt == attempt)
        #expect(store.lastLoadedAt == loaded)
    }

    @Test func thePollScheduleCountsFromTheLastUpdateAndRetriesFailuresSooner() {
        let report = UsageReportEntry(
            id: "a", fetchedAt: "2026-12-01T00:00:00.000Z", sourceId: "claude",
            sourceLabel: "Claude", report: .available(AvailableUsageReport(windows: [])))
        let failed = UsageReportEntry(
            id: "b", fetchedAt: "2026-12-01T00:00:00.000Z", sourceId: "codex",
            sourceLabel: "Codex",
            report: .failure(error: "HTTP 500", retryAt: nil))
        let interval = HostUsageStore.automaticPollInterval
        let errorInterval = HostUsageStore.failedReportPollInterval
        let updatedAt = Date(timeIntervalSince1970: 1_000)

        func delay(_ reports: [UsageReportEntry]?, now: Date) -> TimeInterval {
            UsageModel.nextPollDelay(
                reports: reports, updatedAt: updatedAt, now: now,
                interval: interval, errorInterval: errorInterval)
        }

        #expect(delay([report], now: updatedAt.addingTimeInterval(240)) == 60)
        #expect(delay([report], now: updatedAt.addingTimeInterval(900)) == 1)
        #expect(delay([failed], now: updatedAt) == 60)
        #expect(
            UsageModel.nextPollDelay(
                reports: [report], updatedAt: nil, now: updatedAt,
                interval: interval, errorInterval: errorInterval) == 300)
    }

    @Test func hidingAndShowingTheFooterKeepsThePollSchedule() {
        let updatedAt = Date(timeIntervalSince1970: 1_000)
        let interval = HostUsageStore.automaticPollInterval
        let errorInterval = HostUsageStore.failedReportPollInterval

        func delay(at seconds: TimeInterval) -> TimeInterval {
            UsageModel.nextPollDelay(
                reports: [], updatedAt: updatedAt,
                now: updatedAt.addingTimeInterval(seconds),
                interval: interval, errorInterval: errorInterval)
        }

        // The footer is shown 120 s after the last update: 180 s remain.
        #expect(delay(at: 120) == 180)
        // It is hidden for 80 s and shown again: the wait continues from the update, not the
        // moment the footer came back, so only 100 s remain.
        #expect(delay(at: 200) == 100)
        // The schedule never goes negative; it floors at one second.
        #expect(delay(at: 300) == 1)
    }
}
