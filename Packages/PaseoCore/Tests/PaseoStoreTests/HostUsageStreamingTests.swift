import Foundation
import PaseoFixtures
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// A test-local box, so a handler that runs off the main actor can leave a value behind.
private final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func with<R>(_ body: (inout Value) -> R) -> R {
        lock.lock()
        defer { lock.unlock() }
        return body(&value)
    }
}

/// How a host's report list arrives: one streamed report at a time, then a correlated response.
/// Upstream writes each report straight into what is on screen and settles the order afterwards
/// (`packages/app/src/usage/queries.ts:73-93`, `model.ts:51-99`); these tests hold the store to it.
@Suite @MainActor
struct HostUsageStreamingTests {
    private static func makeServerInfo(
        features extra: [String: Bool] = [:]
    ) throws -> ServerInfo {
        var features = ["usageSources": true]
        features.merge(extra) { _, new in new }
        let object: [String: Any] = [
            "serverId": "srv_STREAM_FIXTURE",
            "hostname": "fixture-host",
            "version": "0.16.0",
            "protocolVersion": 1,
            "features": features,
        ]
        return try JSONDecoder().decode(
            ServerInfo.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func makeStore(
        features extra: [String: Bool] = [:]
    ) throws -> (HostUsageStore, FakeDaemonClient) {
        let client = FakeDaemonClient()
        client.onFetchAgents { _ in try Load.agents() }
        client.onFetchTimeline { _ in try Load.page() }
        client.onSetSubscription { _ in try Load.subscription() }
        client.on(GetDaemonConfigRequest.self) { _ in try Load.daemonConfig(enabled: true) }
        let store = HostUsageStore(client: client)
        store.update(serverInfo: try Self.makeServerInfo(features: extra))
        return (store, client)
    }

    /// A captured update frame, re-addressed to the in-flight request.
    private nonisolated static func update(_ fixture: Data, requestId: String) throws -> Data {
        var object = try JSONSerialization.jsonObject(with: fixture) as? [String: Any] ?? [:]
        var message = object["message"] as? [String: Any] ?? [:]
        var payload = message["payload"] as? [String: Any] ?? [:]
        payload["requestId"] = requestId
        message["payload"] = payload
        object["message"] = message
        return try JSONSerialization.data(withJSONObject: object)
    }

    private nonisolated static func response(error: String? = nil) throws
        -> UsageListReportsResponse
    {
        var object = try JSONSerialization.jsonObject(with: Fixture.usageListReportsResponse())
            as? [String: Any] ?? [:]
        var message = object["message"] as? [String: Any] ?? [:]
        var payload = message["payload"] as? [String: Any] ?? [:]
        payload["error"] = error ?? NSNull()
        message["payload"] = payload
        object["message"] = message
        return try JSONDecoder().decode(
            SessionPayloadEnvelope<UsageListReportsResponse>.self,
            from: try JSONSerialization.data(withJSONObject: object)).payload
    }

    @Test func aStreamedReportIsOnScreenBeforeTheResponseArrives() async throws {
        let (store, client) = try makeStore()
        let claude = try Fixture.usageReportAvailable()
        let seen = Locked<(phase: HostUsageStore.Phase?, count: Int)>((nil, 0))

        client.on(UsageListReportsRequest.self) { request in
            await MainActor.run {
                store.handle(
                    messageType: "usage.list_reports.update",
                    raw: try! Self.update(claude, requestId: request.requestId))
                seen.with { $0 = (store.phase, store.reports.count) }
            }
            return try Self.response()
        }

        let ok = await store.load()
        #expect(ok)
        let duringStream = seen.with { $0 }
        // The first report is drawn while the request is still open, not after the last source.
        #expect(duringStream.count == 1)
        #expect(duringStream.phase == .ready)
        #expect(store.reports.count == 1)
    }

    @Test func aReportTheHostNoLongerSendsLeavesTheList() async throws {
        let (store, client) = try makeStore()
        let claude = try Fixture.usageReportAvailable()
        let copilot = try Fixture.usageReportSecond()
        let script = Locked([claude, copilot])

        client.on(UsageListReportsRequest.self) { request in
            let fixtures = script.with { $0 }
            for fixture in fixtures {
                await MainActor.run {
                    store.handle(
                        messageType: "usage.list_reports.update",
                        raw: try! Self.update(fixture, requestId: request.requestId))
                }
            }
            return try Self.response()
        }

        _ = await store.load()
        #expect(store.reports.map(\.sourceId) == ["claude", "copilot"])

        // The next load streams only the second source; the stale card must go.
        script.with { $0 = [copilot] }
        _ = await store.load()
        #expect(store.reports.map(\.sourceId) == ["copilot"])
    }

    @Test func aFailedResponseWithReportsOnScreenKeepsTheCards() async throws {
        let (store, client) = try makeStore()
        let claude = try Fixture.usageReportAvailable()

        client.on(UsageListReportsRequest.self) { request in
            await MainActor.run {
                store.handle(
                    messageType: "usage.list_reports.update",
                    raw: try! Self.update(claude, requestId: request.requestId))
            }
            return try Self.response(error: "provider exploded")
        }

        let ok = await store.load()
        // Data on screen wins over the failed request (model.ts:131-140).
        #expect(ok)
        #expect(store.phase == .ready)
        #expect(store.error == "provider exploded")
        #expect(store.reports.count == 1)
    }

    @Test func aTransportFailureAfterAPartialStreamKeepsTheCards() async throws {
        let (store, client) = try makeStore()
        let claude = try Fixture.usageReportAvailable()

        client.on(UsageListReportsRequest.self) { request in
            await MainActor.run {
                store.handle(
                    messageType: "usage.list_reports.update",
                    raw: try! Self.update(claude, requestId: request.requestId))
            }
            throw ConnectionError.transport("socket exploded")
        }

        _ = await store.load()
        #expect(store.phase == .ready)
        #expect(store.error != nil)
        #expect(store.reports.count == 1)
    }

    @Test func pollingRunsEveryFiveMinutesAsUpstreamDoes() {
        #expect(HostUsageStore.automaticPollInterval == 300)
    }

    // MARK: Live pushed reports (82415b7c15)

    private nonisolated static func statusFrame(report: UsageReportEntry) throws -> Data {
        let object: [String: Any] = [
            "type": "session",
            "message": [
                "type": "status",
                "payload": [
                    "status": "usage_report_changed",
                    "report": try JSONSerialization.jsonObject(
                        with: JSONEncoder().encode(report)),
                ],
            ],
        ]
        return try JSONSerialization.data(withJSONObject: object)
    }

    private func entry(
        id: String, fetchedAt: String, defaultEnabled: Bool? = nil,
        report: UsageReport = .available(AvailableUsageReport(windows: []))
    ) -> UsageReportEntry {
        UsageReportEntry(
            id: id, fetchedAt: fetchedAt, sourceId: "claude", sourceLabel: "Claude",
            report: report, defaultEnabled: defaultEnabled)
    }

    @Test func aHostThatAdvertisesUsageReportUpdatesSubscribesToTheEvent() throws {
        let (store, client) = try makeStore(features: ["usageReportUpdates": true])
        #expect(store.supportsReportPush)
        // The event name only joins the subscription when the host advertises it.
        let owned = OwnedEventSubscription(client: client)
        owned.update(serverInfo: try Self.makeServerInfo(features: ["usageReportUpdates": true]))
        #expect(owned.events.contains("status.usage_report_changed"))
    }

    @Test func aZeroSeventeenHostNeverSubscribesToTheEvent() throws {
        let features = ["usageReportUpdates": false]
        let (store, client) = try makeStore(features: features)
        #expect(!store.supportsReportPush)
        let owned = OwnedEventSubscription(client: client)
        owned.update(serverInfo: try Self.makeServerInfo(features: features))
        #expect(!owned.events.contains("status.usage_report_changed"))
        // The whole subscription request therefore names no unknown event.
        await owned.connected()
        let request = try #require(client.requests(SessionEventsSetSubscriptionRequest.self).first)
        #expect(!request.events.contains("status.usage_report_changed"))
    }

    @Test func aPushedReportReplacesItsCopyAndKeepsThePollSchedule() async throws {
        let (store, _) = try makeStore(features: ["usageReportUpdates": true])
        let shown = entry(
            id: "a", fetchedAt: "2026-12-01T00:00:00.000Z", defaultEnabled: false)
        store.handle(messageType: "status", raw: try Self.statusFrame(report: shown))
        #expect(store.reports.count == 1)

        let pushed = entry(
            id: "a", fetchedAt: "2026-12-01T00:05:00.000Z",
            report: .available(AvailableUsageReport(planLabel: "Streamed", windows: [])))
        store.handle(messageType: "status", raw: try Self.statusFrame(report: pushed))
        #expect(store.reports.count == 1)
        #expect(store.reports[0].fetchedAt == pushed.fetchedAt)
        // The push carries usage only: the listed hint stays.
        #expect(store.reports[0].defaultEnabled == false)
        // A push never moves the poll schedule.
        #expect(store.reportsUpdatedAt == nil)
    }

    @Test func anOlderPushedReportIsIgnored() throws {
        let (store, _) = try makeStore(features: ["usageReportUpdates": true])
        let shown = entry(id: "a", fetchedAt: "2026-12-01T08:00:00.000Z")
        store.handle(messageType: "status", raw: try Self.statusFrame(report: shown))
        let older = entry(id: "a", fetchedAt: "2026-12-01T07:00:00.000Z")
        store.handle(messageType: "status", raw: try Self.statusFrame(report: older))
        #expect(store.reports.first?.fetchedAt == shown.fetchedAt)
    }

    @Test func aPushedReportForAnUnknownAccountChangesNothing() throws {
        let (store, _) = try makeStore(features: ["usageReportUpdates": true])
        let shown = entry(id: "a", fetchedAt: "2026-12-01T07:00:00.000Z")
        store.handle(messageType: "status", raw: try Self.statusFrame(report: shown))
        let pushed = entry(id: "b", fetchedAt: "2026-12-01T08:00:00.000Z")
        store.handle(messageType: "status", raw: try Self.statusFrame(report: pushed))
        #expect(store.reports.map(\.id) == ["a"])
    }
}
