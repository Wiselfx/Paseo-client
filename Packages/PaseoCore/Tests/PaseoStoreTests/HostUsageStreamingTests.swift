import Foundation
import PaseoFixtures
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// Lets two concurrent loads meet inside their request handlers before either answers.
private actor NamedGate {
    private var opened: Set<String> = []
    private var waiters: [String: CheckedContinuation<Void, Never>] = [:]

    func open(_ name: String) {
        opened.insert(name)
        waiters.removeValue(forKey: name)?.resume()
    }

    func wait(_ name: String) async {
        if opened.contains(name) { return }
        await withCheckedContinuation { waiters[name] = $0 }
    }
}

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

    /// A card refresh and the host-wide poll can overlap. Each load keeps its own streamed
    /// reports, so neither load's response may drop the other load's account.
    @Test func overlappingLoadsKeepEachOthersStreamedReports() async throws {
        let (store, client) = try makeStore()
        let claude = try Fixture.usageReportAvailable()
        let copilot = try Fixture.usageReportSecond()
        let gate = NamedGate()

        client.on(UsageListReportsRequest.self) { request in
            if request.reportIds == ["a"] {
                await gate.open("a")
                await gate.wait("b")
                await MainActor.run {
                    store.handle(
                        messageType: "usage.list_reports.update",
                        raw: try! Self.update(claude, requestId: request.requestId))
                }
            } else {
                await gate.open("b")
                await gate.wait("a")
                await MainActor.run {
                    store.handle(
                        messageType: "usage.list_reports.update",
                        raw: try! Self.update(copilot, requestId: request.requestId))
                }
            }
            return try Self.emptyResponse()
        }

        async let first = store.load(forceRefresh: true, reportIds: ["a"])
        async let second = store.load(forceRefresh: true, reportIds: ["b"])
        let (firstOK, secondOK) = await (first, second)
        #expect(firstOK)
        #expect(secondOK)
        #expect(store.reports.count == 2)
        #expect(Set(store.reports.map(\.sourceId)) == Set(["claude", "copilot"]))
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

    private nonisolated static func statusFrame(
        id: String, fetchedAt: String, defaultEnabled: Bool? = nil,
        reportJSON: String = #"{"status":"available","windows":[]}"#
    ) throws -> Data {
        let hint = defaultEnabled.map { ",\"defaultEnabled\":\($0)" } ?? ""
        let envelope = """
        {"type":"session","message":{"type":"status","payload":{"status":"usage_report_changed","report":{"id":"\(id)","account":{},"fetchedAt":"\(fetchedAt)"\(hint),"sourceId":"claude","sourceLabel":"Claude","report":\(reportJSON)}}}}
        """
        return Data(envelope.utf8)
    }

    /// A streamed `usage.list_reports.update`, re-addressed to a request.
    private nonisolated static func updateFrame(
        id: String, fetchedAt: String, requestId: String, defaultEnabled: Bool? = nil
    ) -> Data {
        let hint = defaultEnabled.map { ",\"defaultEnabled\":\($0)" } ?? ""
        let envelope = """
        {"type":"session","message":{"type":"usage.list_reports.update","payload":{"requestId":"\(requestId)","report":{"id":"\(id)","account":{},"fetchedAt":"\(fetchedAt)"\(hint),"sourceId":"claude","sourceLabel":"Claude","report":{"status":"available","windows":[]}}}}}
        """
        return Data(envelope.utf8)
    }

    /// Shows one report in the store through a real load, so a push has a listed copy to replace.
    private func seed(
        _ store: HostUsageStore, _ client: FakeDaemonClient,
        id: String, fetchedAt: String, defaultEnabled: Bool? = nil
    ) async throws {
        client.on(UsageListReportsRequest.self) { request in
            await MainActor.run {
                store.handle(
                    messageType: "usage.list_reports.update",
                    raw: Self.updateFrame(
                        id: id, fetchedAt: fetchedAt, requestId: request.requestId,
                        defaultEnabled: defaultEnabled))
            }
            return try Self.response()
        }
        _ = await store.load()
        #expect(store.reports.map(\.id) == [id])
    }

    @Test func aHostThatAdvertisesUsageReportUpdatesSubscribesToTheEvent() throws {
        let (store, client) = try makeStore(features: ["usageReportUpdates": true])
        #expect(store.supportsReportPush)
        // The event name only joins the subscription when the host advertises it.
        let owned = OwnedEventSubscription(client: client)
        owned.update(serverInfo: try Self.makeServerInfo(features: ["usageReportUpdates": true]))
        #expect(owned.events.contains("status.usage_report_changed"))
    }

    @Test func aZeroSeventeenHostNeverSubscribesToTheEvent() async throws {
        // 0.17.4 speaks owned subscriptions but predates `usageReportUpdates`, so the event name
        // must stay out of the request, not keep the request from being sent at all.
        let features = ["ownedSubscriptions": true, "usageReportUpdates": false]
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
        let (store, client) = try makeStore(features: ["usageReportUpdates": true])
        let shownFetchedAt = "2026-12-01T00:00:00.000Z"
        try await seed(
            store, client, id: "a", fetchedAt: shownFetchedAt, defaultEnabled: false)
        let scheduleBefore = store.lastPollUpdatedAt

        let pushedFetchedAt = "2026-12-01T00:05:00.000Z"
        store.handle(
            messageType: "status",
            raw: try Self.statusFrame(
                id: "a", fetchedAt: pushedFetchedAt,
                reportJSON: #"{"status":"available","planLabel":"Streamed","windows":[]}"#))
        #expect(store.reports.count == 1)
        #expect(store.reports[0].fetchedAt == pushedFetchedAt)
        // The push carries usage only: the listed hint stays.
        #expect(store.reports[0].defaultEnabled == false)
        // A push never moves the poll schedule.
        #expect(store.lastPollUpdatedAt == scheduleBefore)
    }

    @Test func anOlderPushedReportIsIgnored() async throws {
        let (store, client) = try makeStore(features: ["usageReportUpdates": true])
        try await seed(store, client, id: "a", fetchedAt: "2026-12-01T08:00:00.000Z")
        store.handle(
            messageType: "status",
            raw: try Self.statusFrame(id: "a", fetchedAt: "2026-12-01T07:00:00.000Z"))
        #expect(store.reports.first?.fetchedAt == "2026-12-01T08:00:00.000Z")
    }

    @Test func aPushedReportForAnUnknownAccountChangesNothing() async throws {
        let (store, client) = try makeStore(features: ["usageReportUpdates": true])
        try await seed(store, client, id: "a", fetchedAt: "2026-12-01T07:00:00.000Z")
        store.handle(
            messageType: "status",
            raw: try Self.statusFrame(id: "b", fetchedAt: "2026-12-01T08:00:00.000Z"))
        #expect(store.reports.map(\.id) == ["a"])
    }
}
