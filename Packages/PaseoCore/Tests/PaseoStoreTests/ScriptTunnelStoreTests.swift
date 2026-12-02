import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// Provider caching, the open/close RPCs and the per-script row state. Everything is gated on
/// `features.workspaceScriptTunnels`; the owner's 0.17.4 host must see and send nothing.
@Suite @MainActor
struct ScriptTunnelStoreTests {
    // MARK: Fixtures

    nonisolated private static func serverInfo(features: [String: Bool]) throws -> ServerInfo {
        let object: [String: Any] = [
            "serverId": "srv_tunnels",
            "hostname": "fixture-host",
            "version": "0.19.0",
            "protocolVersion": 1,
            "features": features,
        ]
        return try JSONDecoder().decode(
            ServerInfo.self, from: JSONSerialization.data(withJSONObject: object))
    }

    nonisolated private static func operation(
        requestId: String, workspaceId: String, scriptName: String, error: String?
    ) throws -> WorkspaceScriptOperation {
        var payload: [String: Any] = [
            "requestId": requestId,
            "workspaceId": workspaceId,
            "scriptName": scriptName,
        ]
        if let error {
            payload["error"] = error
        } else {
            payload["error"] = NSNull()
        }
        return try JSONDecoder().decode(
            WorkspaceScriptOperation.self,
            from: JSONSerialization.data(withJSONObject: payload))
    }

    nonisolated private static func providers(_ count: Int = 1) -> TunnelProvidersListResponse {
        TunnelProvidersListResponse(
            requestId: "providers",
            providers: (0..<count).map { index in
                TunnelProviderInfo(
                    id: "provider-\(index)", pluginId: "builtin.tunnels",
                    label: "Provider \(index)",
                    availability: .available(detail: nil))
            })
    }

    nonisolated private static func script(
        name: String = "web", lifecycle: WorkspaceScriptLifecycle = .running,
        port: Int? = 3000, tunnel: WorkspaceScriptTunnel? = nil
    ) -> WorkspaceScript {
        WorkspaceScript(
            scriptName: name, type: .service, hostname: name, port: port, tunnel: tunnel,
            lifecycle: lifecycle)
    }

    nonisolated private static func tunnel(
        state: TunnelExposureState, url: String? = "https://demo.trycloudflare.com",
        error: String? = nil
    ) -> WorkspaceScriptTunnel {
        WorkspaceScriptTunnel(
            exposureId: "service:wks_1:web", providerId: "cloudflared", state: state, url: url,
            stability: .ephemeral, detail: nil, error: error)
    }

    private static func makeStore(
        features: [String: Bool] = ["workspaceScriptTunnels": true],
        client: FakeDaemonClient = FakeDaemonClient(), clock: TestClock = TestClock()
    ) throws -> (ScriptTunnelStore, FakeDaemonClient) {
        let store = ScriptTunnelStore(client: client, now: { clock.now })
        store.update(serverInfo: try serverInfo(features: features))
        return (store, client)
    }

    // MARK: Gate

    @Test func tunnelProvidersAloneDoesNotUnlockTheFeature() async throws {
        let (store, client) = try Self.makeStore(
            features: ["tunnelProviders": true])
        #expect(store.supportsTunnels == false)
        await store.loadProviders()
        await store.openTunnel(scriptName: "web", providerId: "cloudflared", in: "wks_1")
        await store.closeTunnel(scriptName: "web", in: "wks_1")
        #expect(client.requests.isEmpty)
        #expect(store.providersStatus == .idle)
    }

    @Test func theNewGateUnlocksTunnels() throws {
        let (store, _) = try Self.makeStore()
        #expect(store.supportsTunnels)
    }

    @Test func turningTheGateOffClearsProvidersAndErrors() async throws {
        let (store, client) = try Self.makeStore()
        client.on(TunnelProvidersListRequest.self) { _ in Self.providers() }
        await store.loadProviders()
        #expect(store.providers.count == 1)

        client.on(OpenWorkspaceScriptTunnelRequest.self) { request in
            try Self.operation(
                requestId: request.requestId, workspaceId: request.workspaceId,
                scriptName: request.scriptName, error: "permission denied")
        }
        _ = await store.openTunnel(scriptName: "web", providerId: "provider-0", in: "wks_1")
        #expect(store.error(for: "web", in: "wks_1") != nil)

        store.update(serverInfo: try Self.serverInfo(features: [:]))
        #expect(!store.supportsTunnels)
        #expect(store.providers.isEmpty)
        #expect(store.providersStatus == .idle)
        #expect(store.error(for: "web", in: "wks_1") == nil)
    }

    // MARK: Provider cache

    @Test func providerListIsCachedForFifteenSeconds() async throws {
        let clock = TestClock()
        let (store, client) = try Self.makeStore(clock: clock)
        client.on(TunnelProvidersListRequest.self) { _ in Self.providers() }

        await store.loadProviders()
        #expect(client.requests(TunnelProvidersListRequest.self).count == 1)
        #expect(store.providersStatus == .ready)

        clock.advance(seconds: 5)
        await store.loadProviders()
        #expect(client.requests(TunnelProvidersListRequest.self).count == 1)

        clock.advance(seconds: 11)
        await store.loadProviders()
        #expect(client.requests(TunnelProvidersListRequest.self).count == 2)
    }

    @Test func aFailedLoadIsRetriedByTheNextCall() async throws {
        let (store, client) = try Self.makeStore()
        let attempts = AttemptCounter()
        client.on(TunnelProvidersListRequest.self) { _ in
            if attempts.next() == 1 { throw FakeDaemonClient.FakeError.noHandler("boom") }
            return Self.providers()
        }

        await store.loadProviders()
        #expect(store.providersStatus == .failed)
        #expect(store.providersError != nil)

        // No force needed: a failed status is never served from the cache.
        await store.loadProviders()
        #expect(client.requests(TunnelProvidersListRequest.self).count == 2)
        #expect(store.providersStatus == .ready)
        #expect(store.providersError == nil)
    }

    @Test func aRetryAfterAFailedRefreshShowsLoadingWithAPopulatedList() async throws {
        let (store, client) = try Self.makeStore()
        client.on(TunnelProvidersListRequest.self) { _ in Self.providers() }
        await store.loadProviders()
        #expect(store.providersStatus == .ready)

        // A failed forced refresh leaves the old list populated under a failure.
        client.on(TunnelProvidersListRequest.self) { _ in
            throw FakeDaemonClient.FakeError.noHandler("boom")
        }
        await store.loadProviders(force: true)
        #expect(store.providersStatus == .failed)
        #expect(store.providers.count == 1)

        // The retry must show work instead of keeping the failure view on screen.
        let gate = Gate()
        client.on(TunnelProvidersListRequest.self) { _ in
            await gate.wait()
            return Self.providers()
        }
        let retry = Task { await store.loadProviders(force: true) }
        #expect(await eventually { store.providersStatus == .loading })
        // The list stays on screen while the retry runs.
        #expect(store.providers.count == 1)

        await gate.open()
        await retry.value
        #expect(store.providersStatus == .ready)
    }

    @Test func aCancelledProviderLoadIsNotRecordedAsAFailure() async throws {
        let (store, client) = try Self.makeStore()
        client.on(TunnelProvidersListRequest.self) { _ in throw CancellationError() }

        // Dismissing the picker mid-request cancels the load; the next open reloads.
        await store.loadProviders()
        #expect(store.providersStatus == .idle)
        #expect(store.providersError == nil)

        client.on(TunnelProvidersListRequest.self) { _ in Self.providers() }
        await store.loadProviders()
        #expect(store.providersStatus == .ready)
        #expect(store.providers.count == 1)
    }

    @Test func aCancelledRefreshKeepsAPopulatedListReady() async throws {
        let (store, client) = try Self.makeStore()
        client.on(TunnelProvidersListRequest.self) { _ in Self.providers() }
        await store.loadProviders()
        #expect(store.providersStatus == .ready)

        client.on(TunnelProvidersListRequest.self) { _ in throw CancellationError() }
        await store.loadProviders(force: true)
        #expect(store.providersStatus == .ready)
        #expect(store.providers.count == 1)
        #expect(store.providersError == nil)
    }

    @Test func concurrentLoadsSendOneRequest() async throws {
        let (store, client) = try Self.makeStore()
        let gate = Gate()
        client.on(TunnelProvidersListRequest.self) { _ in
            await gate.wait()
            return Self.providers()
        }

        let first = Task { await store.loadProviders() }
        #expect(await eventually { client.requests(TunnelProvidersListRequest.self).count == 1 })
        let second = Task { await store.loadProviders() }
        await gate.open()
        await first.value
        await second.value
        #expect(client.requests(TunnelProvidersListRequest.self).count == 1)
    }

    // MARK: Open / close

    @Test func openSendsTheRequestAndTracksItsProgress() async throws {
        let (store, client) = try Self.makeStore()
        let gate = Gate()
        client.on(OpenWorkspaceScriptTunnelRequest.self) { request in
            await gate.wait()
            return try Self.operation(
                requestId: request.requestId, workspaceId: request.workspaceId,
                scriptName: request.scriptName, error: nil)
        }

        let task = Task {
            await store.openTunnel(scriptName: "web", providerId: "cloudflared", in: "wks_1")
        }
        #expect(await eventually { store.isOpening("web", in: "wks_1") })

        await gate.open()
        let opened = await task.value
        #expect(opened)
        #expect(!store.isOpening("web", in: "wks_1"))
        #expect(store.error(for: "web", in: "wks_1") == nil)

        let request = try #require(client.requests(OpenWorkspaceScriptTunnelRequest.self).first)
        #expect(request.workspaceId == "wks_1")
        #expect(request.scriptName == "web")
        #expect(request.providerId == "cloudflared")
    }

    @Test func closeSendsTheRequestAndTracksItsProgress() async throws {
        let (store, client) = try Self.makeStore()
        let gate = Gate()
        client.on(CloseWorkspaceScriptTunnelRequest.self) { request in
            await gate.wait()
            return try Self.operation(
                requestId: request.requestId, workspaceId: request.workspaceId,
                scriptName: request.scriptName, error: nil)
        }

        let task = Task { await store.closeTunnel(scriptName: "web", in: "wks_1") }
        #expect(await eventually { store.isClosing("web", in: "wks_1") })

        await gate.open()
        let closed = await task.value
        #expect(closed)
        #expect(!store.isClosing("web", in: "wks_1"))

        let request = try #require(client.requests(CloseWorkspaceScriptTunnelRequest.self).first)
        #expect(request.workspaceId == "wks_1")
        #expect(request.scriptName == "web")
    }

    @Test func theHostsErrorTextIsSurfacedAndNotRetriedTwice() async throws {
        let (store, client) = try Self.makeStore()
        client.on(OpenWorkspaceScriptTunnelRequest.self) { request in
            try Self.operation(
                requestId: request.requestId, workspaceId: request.workspaceId,
                scriptName: request.scriptName, error: "Missing permission: tunnel.manage")
        }

        let opened = await store.openTunnel(
            scriptName: "web", providerId: "cloudflared", in: "wks_1")
        #expect(!opened)
        #expect(store.error(for: "web", in: "wks_1") == "Missing permission: tunnel.manage")
    }

    @Test func anRPCErrorKeepsTheHostsSentence() async throws {
        let (store, client) = try Self.makeStore()
        let refusal = "Session is not authorized for workspace.script.tunnel.open.request"
        client.on(OpenWorkspaceScriptTunnelRequest.self) { _ in
            throw ConnectionError.rpcError(code: "unauthorized", message: refusal)
        }

        let opened = await store.openTunnel(
            scriptName: "web", providerId: "cloudflared", in: "wks_1")
        #expect(!opened)
        #expect(store.error(for: "web", in: "wks_1") == refusal)
    }

    @Test func aTransportFailureAlsoLeavesAnError() async throws {
        let (store, client) = try Self.makeStore()
        client.on(CloseWorkspaceScriptTunnelRequest.self) { _ in
            throw FakeDaemonClient.FakeError.noHandler("disconnected")
        }

        let closed = await store.closeTunnel(scriptName: "web", in: "wks_1")
        #expect(!closed)
        #expect(store.error(for: "web", in: "wks_1") != nil)
    }

    @Test func aScriptKeepsOneOpenRequestInFlight() async throws {
        let (store, client) = try Self.makeStore()
        let gate = Gate()
        client.on(OpenWorkspaceScriptTunnelRequest.self) { request in
            await gate.wait()
            return try Self.operation(
                requestId: request.requestId, workspaceId: request.workspaceId,
                scriptName: request.scriptName, error: nil)
        }

        let first = Task {
            await store.openTunnel(scriptName: "web", providerId: "cloudflared", in: "wks_1")
        }
        #expect(await eventually { store.isOpening("web", in: "wks_1") })
        let duplicate = await store.openTunnel(
            scriptName: "web", providerId: "cloudflared", in: "wks_1")
        #expect(!duplicate)

        await gate.open()
        _ = await first.value
        #expect(client.requests(OpenWorkspaceScriptTunnelRequest.self).count == 1)
    }

    // MARK: Reconciling row errors

    @Test func readyOrStoppedScriptsClearTheirError() async throws {
        let (store, client) = try Self.makeStore()
        client.on(OpenWorkspaceScriptTunnelRequest.self) { request in
            try Self.operation(
                requestId: request.requestId, workspaceId: request.workspaceId,
                scriptName: request.scriptName, error: "refused")
        }

        _ = await store.openTunnel(scriptName: "web", providerId: "cloudflared", in: "wks_1")
        #expect(store.error(for: "web", in: "wks_1") == "refused")

        // Still running with no tunnel: the error stays under the row.
        store.reconcile([Self.script()], in: "wks_1")
        #expect(store.error(for: "web", in: "wks_1") == "refused")

        // Tunnel recovered.
        store.reconcile(
            [Self.script(tunnel: Self.tunnel(state: .ready))], in: "wks_1")
        #expect(store.error(for: "web", in: "wks_1") == nil)

        _ = await store.openTunnel(scriptName: "web", providerId: "cloudflared", in: "wks_1")
        #expect(store.error(for: "web", in: "wks_1") == "refused")

        // Service stopped.
        store.reconcile([Self.script(lifecycle: .stopped)], in: "wks_1")
        #expect(store.error(for: "web", in: "wks_1") == nil)

        _ = await store.openTunnel(scriptName: "web", providerId: "cloudflared", in: "wks_1")
        #expect(store.error(for: "web", in: "wks_1") == "refused")

        // Script disappeared from the snapshot.
        store.reconcile([], in: "wks_1")
        #expect(store.error(for: "web", in: "wks_1") == nil)
    }

    @Test func errorsAreScopedToTheirWorkspace() async throws {
        let (store, client) = try Self.makeStore()
        client.on(OpenWorkspaceScriptTunnelRequest.self) { request in
            try Self.operation(
                requestId: request.requestId, workspaceId: request.workspaceId,
                scriptName: request.scriptName, error: "refused")
        }

        _ = await store.openTunnel(scriptName: "web", providerId: "cloudflared", in: "wks_1")
        store.reconcile([Self.script(lifecycle: .stopped)], in: "wks_2")
        #expect(store.error(for: "web", in: "wks_1") == "refused")
        #expect(store.error(for: "web", in: "wks_2") == nil)
    }

    @Test func providerLabelFallsBackToTheIdentifier() async throws {
        let (store, client) = try Self.makeStore()
        client.on(TunnelProvidersListRequest.self) { _ in Self.providers(2) }
        await store.loadProviders()
        #expect(store.providerLabel(for: "provider-1") == "Provider 1")
        #expect(store.providerLabel(for: "gone") == "gone")
    }
}

// MARK: - Test helpers

private final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var date: Date

    init(_ date: Date = Date(timeIntervalSince1970: 1_000_000)) {
        self.date = date
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return date
    }

    func advance(seconds: TimeInterval) {
        lock.lock()
        date = date.addingTimeInterval(seconds)
        lock.unlock()
    }
}

private final class AttemptCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    func next() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }
}
