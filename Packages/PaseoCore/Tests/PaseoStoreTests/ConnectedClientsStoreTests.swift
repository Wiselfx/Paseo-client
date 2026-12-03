import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// The Devices card's store (upstream 914143e8b0): gated on `features.connectedClients` and
/// `access.manage`, lists and observes sessions, and applies pushed snapshots.
@Suite @MainActor
struct ConnectedClientsStoreTests {
    private func serverInfo(
        features: [String: Bool], permissions: [String]? = nil
    ) throws -> ServerInfo {
        var object: [String: Any] = [
            "serverId": "srv_DEVICES",
            "protocolVersion": 1,
            "features": features,
        ]
        if let permissions { object["permissions"] = permissions }
        return try JSONDecoder().decode(
            ServerInfo.self, from: JSONSerialization.data(withJSONObject: object))
    }

    private func sessionJSON(
        _ id: String, current: Bool = false, socketCount: Int = 1,
        connectsAt: String = "2026-12-01T00:00:00.000Z"
    ) -> [String: Any] {
        [
            "sessionId": id, "principalId": "p_\(id)",
            "isCurrentSession": current, "name": id, "platform": "ios",
            "clientType": "mobile", "appVersion": "1.0.0", "transport": "tailscale",
            "permissions": ["daemon.read", "workspace.read"],
            "connectedAt": connectsAt, "socketCount": socketCount,
        ]
    }

    private func response(
        subscriptionId: String = "sub_1", sessions: [[String: Any]]
    ) throws -> DaemonClientsListRequest.Response {
        let envelope = try JSONSerialization.data(withJSONObject: [
            "type": "session",
            "message": ["type": "daemon.clients.list.response", "payload": [
                "requestId": "r", "subscriptionId": subscriptionId, "sessions": sessions,
            ]],
        ])
        return try JSONDecoder().decode(
            SessionPayloadEnvelope<DaemonClientsListRequest.Response>.self, from: envelope
        ).payload
    }

    @Test func aHostWithoutTheFeatureIsNeverAsked() async throws {
        let client = FakeDaemonClient()
        let store = ConnectedClientsStore(client: client)
        store.update(serverInfo: try serverInfo(features: ["connectedClients": false]))
        #expect(store.phase == .unsupported)

        await store.load()
        #expect(store.phase == .unsupported)
        #expect(client.requests(DaemonClientsListRequest.self).isEmpty)
    }

    @Test func aSessionWithoutAccessManageIsNotAsked() async throws {
        let client = FakeDaemonClient()
        let store = ConnectedClientsStore(client: client)
        store.update(serverInfo: try serverInfo(
            features: ["connectedClients": true], permissions: ["daemon.read"]))
        #expect(store.phase == .permissionRequired)

        await store.load()
        #expect(store.phase == .permissionRequired)
        #expect(client.requests(DaemonClientsListRequest.self).isEmpty)
    }

    @Test func aSupportedHostIsListedAndObserved() async throws {
        let client = FakeDaemonClient()
        let listed = try response(sessions: [sessionJSON("a"), sessionJSON("b", current: true)])
        client.on(DaemonClientsListRequest.self) { _ in listed }
        let store = ConnectedClientsStore(client: client)
        store.update(serverInfo: try serverInfo(features: ["connectedClients": true]))

        await store.load()
        #expect(store.phase == .ready)
        #expect(store.sessions.map(\.sessionId) == ["a", "b"])
        // This device sorts first.
        #expect(store.orderedSessions.first?.sessionId == "b")
        #expect(client.requests(DaemonClientsListRequest.self).first?.observe == true)
    }

    @Test func thisDeviceComesFirstAndTheDaemonOrderOtherwise() async throws {
        let client = FakeDaemonClient()
        let listed = try response(sessions: [
            sessionJSON("a"), sessionJSON("b", current: true), sessionJSON("c"),
        ])
        client.on(DaemonClientsListRequest.self) { _ in listed }
        let store = ConnectedClientsStore(client: client)
        store.update(serverInfo: try serverInfo(features: ["connectedClients": true]))

        await store.load()
        // A stable partition, not a comparator that answers false for ties.
        #expect(store.orderedSessions.map(\.sessionId) == ["b", "a", "c"])
    }

    @Test func leavingTheCardReleasesTheObservation() async throws {
        let client = FakeDaemonClient()
        let listed = try response(sessions: [sessionJSON("a")])
        client.on(DaemonClientsListRequest.self) { _ in listed }
        client.on(SubscriptionReleaseRequest.self) { request in
            SubscriptionReleaseRequest.Response(
                requestId: "r", subscriptionId: request.subscriptionId)
        }
        let store = ConnectedClientsStore(client: client)
        store.update(serverInfo: try serverInfo(features: ["connectedClients": true]))

        await store.load()
        #expect(store.phase == .ready)

        await store.stopObserving()
        #expect(store.phase == .idle)
        let released = try #require(
            client.requests(SubscriptionReleaseRequest.self).first)
        #expect(released.subscriptionId == "sub_1")

        // A frame that races the release must not re-open an observation nobody reads.
        store.handle(
            messageType: "daemon.clients.changed",
            raw: try changed(subscriptionId: "sub_1", sessions: [sessionJSON("b")]))
        #expect(store.sessions.map(\.sessionId) == ["a"])
    }

    @Test func aPushedSnapshotReplacesTheList() async throws {
        let client = FakeDaemonClient()
        let listed = try response(sessions: [sessionJSON("a")])
        client.on(DaemonClientsListRequest.self) { _ in listed }
        let store = ConnectedClientsStore(client: client)
        store.update(serverInfo: try serverInfo(features: ["connectedClients": true]))
        await store.load()
        #expect(store.phase == .ready)
        #expect(store.sessions.map(\.sessionId) == ["a"])

        store.handle(
            messageType: "daemon.clients.changed",
            raw: try changed(subscriptionId: "sub_1", sessions: [sessionJSON("b")]))
        #expect(store.sessions.map(\.sessionId) == ["b"])

        // A frame for another subscription is ignored.
        store.handle(
            messageType: "daemon.clients.changed",
            raw: try changed(subscriptionId: "other", sessions: [sessionJSON("c")]))
        #expect(store.sessions.map(\.sessionId) == ["b"])
    }

    @Test func anAccessDeniedErrorBecomesThePermissionState() async throws {
        let client = FakeDaemonClient()
        client.on(DaemonClientsListRequest.self) { _ in
            // The daemon's `rpc_error` shape for a missing `access.manage`.
            throw ConnectionError.protocolViolation(
                "access_denied: Session is not authorized for daemon.clients.list.request")
        }
        let store = ConnectedClientsStore(client: client)
        store.update(serverInfo: try serverInfo(features: ["connectedClients": true]))

        await store.load()
        #expect(store.phase == .permissionRequired)
    }

    @Test func aTransportFailureThatMentionsAccessIsNotADenial() async throws {
        let client = FakeDaemonClient()
        client.on(DaemonClientsListRequest.self) { _ in
            throw ConnectionError.transport("Cannot access socket")
        }
        let store = ConnectedClientsStore(client: client)
        store.update(serverInfo: try serverInfo(features: ["connectedClients": true]))

        await store.load()
        if case .failed = store.phase {} else {
            Issue.record("expected .failed, got \(store.phase)")
        }
    }

    // MARK: Scope summary and duration (scope-summary.ts)

    @Test func permissionsSummarizeLikeUpstream() {
        #expect(ConnectedClientsFormat.summarize(DaemonPermission.all) == .full)
        #expect(
            ConnectedClientsFormat.summarize([.daemonRead, .workspaceRead]) == .readOnly)
        #expect(ConnectedClientsFormat.summarize([.workspaceRead]) == .readOnly)
        #expect(
            ConnectedClientsFormat.summarize([.hubExecute, .workspaceRead]) == .count(2))
        #expect(ConnectedClientsFormat.summarize([]) == .count(0))
        // A newer daemon's unknown scope is not one of the nine known permissions: eight known
        // plus one unknown must not read as full access.
        #expect(
            ConnectedClientsFormat.summarize(
                Array(DaemonPermission.all.dropLast()) + [.unknown("future.scope")])
                == .count(9))

        #expect(ConnectedClientsFormat.scopeLabel(.full) == "Full access")
        #expect(ConnectedClientsFormat.scopeLabel(.readOnly) == "Read-only")
        #expect(ConnectedClientsFormat.scopeLabel(.count(0)) == "None")
        #expect(ConnectedClientsFormat.scopeLabel(.count(1)) == "1 scope")
        #expect(ConnectedClientsFormat.scopeLabel(.count(4)) == "4 scopes")
    }

    @Test func connectedDurationsFloorToTheLargestUnit() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func duration(_ secondsAgo: TimeInterval) -> ConnectedDuration? {
            ConnectedClientsFormat.duration(
                ISO8601DateFormatter().string(from: now.addingTimeInterval(-secondsAgo)),
                now: now)
        }
        #expect(duration(30) == .justNow)
        #expect(duration(14 * 60) == .minutes(14))
        #expect(duration(2 * 3600) == .hours(2))
        #expect(duration(3 * 86_400) == .days(3))
        #expect(ConnectedClientsFormat.duration("not-a-date", now: now) == nil)

        #expect(ConnectedClientsFormat.durationLabel(.justNow) == "Just now")
        #expect(ConnectedClientsFormat.durationLabel(.minutes(14)) == "14m ago")
        #expect(ConnectedClientsFormat.durationLabel(.hours(2)) == "2h ago")
        #expect(ConnectedClientsFormat.durationLabel(.days(3)) == "3d ago")
    }

    // MARK: Helpers

    private func changed(
        subscriptionId: String, sessions: [[String: Any]]
    ) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "type": "session",
            "message": ["type": "daemon.clients.changed", "payload": [
                "subscriptionId": subscriptionId, "sessions": sessions,
            ]],
        ])
    }
}
