import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// ST19: Settings updates a host daemon and reports the daemon's progress phases. The update
/// response arrives before the daemon restarts, so success is only reported after a replacement
/// worker answers with the installed version. Upstream:
/// `packages/app/src/screens/settings/daemon-lifecycle.ts:61-93`.
@Suite @MainActor
struct HostDaemonUpdateTests {
    private func serverInfo(
        selfUpdate: Bool = true, status: Bool = true, desktopManaged: Bool = false
    ) throws -> ServerInfo {
        let json = #"{"status":"server_info","serverId":"srv_1","version":"1.0.0","desktopManaged":\#(desktopManaged),"features":{"daemonSelfUpdate":\#(selfUpdate),"daemonStatusRpc":\#(status)}}"#
        return try JSONDecoder().decode(ServerInfo.self, from: Data(json.utf8))
    }

    private func status(
        pid: Int, version: String = "1.0.0"
    ) -> DaemonGetStatusRequest.Response {
        .init(requestId: "status", serverId: "srv_1", version: version, pid: pid)
    }

    @Test func reportsCompleteOnlyAfterTheReplacementWorkerAnswers() async throws {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)
        store.serverInfoChanged(try serverInfo())
        let queue = StatusQueue([status(pid: 10), status(pid: 11, version: "1.1.0")])
        client.on(DaemonGetStatusRequest.self) { _ in await queue.next() }
        client.on(DaemonUpdateRequest.self) { request in
            DaemonUpdateRequest.Response(
                requestId: request.requestId, success: true, error: nil,
                previousVersion: "1.0.0", newVersion: "1.1.0")
        }

        await store.updateDaemon()

        #expect(store.daemonUpdate == .complete(workerVersion: "1.1.0"))
        let sent = try #require(client.requests(DaemonUpdateRequest.self).first)
        #expect(sent.requestId == "settings_daemon_update_srv_1")
        #expect(client.requests(DaemonGetStatusRequest.self).count == 2)
    }

    @Test func aRefusedInstallShowsTheDaemonsError() async throws {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)
        store.serverInfoChanged(try serverInfo())
        client.on(DaemonGetStatusRequest.self) { _ in
            DaemonGetStatusRequest.Response(
                requestId: "status", serverId: "srv_1", version: "1.0.0", pid: 10)
        }
        client.on(DaemonUpdateRequest.self) { request in
            DaemonUpdateRequest.Response(
                requestId: request.requestId, success: false, error: "npm failed",
                previousVersion: "1.0.0", newVersion: nil)
        }

        await store.updateDaemon()

        #expect(
            store.daemonUpdate
                == .failed(
                    title: "Update failed",
                    message: "Failed to update the daemon: npm failed"))
    }

    @Test func anInstalledVersionTheWorkerDoesNotReportIsAFailure() async throws {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)
        store.serverInfoChanged(try serverInfo())
        let queue = StatusQueue([status(pid: 10), status(pid: 11, version: "1.0.5")])
        client.on(DaemonGetStatusRequest.self) { _ in await queue.next() }
        client.on(DaemonUpdateRequest.self) { request in
            DaemonUpdateRequest.Response(
                requestId: request.requestId, success: true, error: nil,
                previousVersion: "1.0.0", newVersion: "1.1.0")
        }

        await store.updateDaemon()

        #expect(
            store.daemonUpdate
                == .failed(
                    title: "Update failed",
                    message:
                        "Package installed; replacement worker version was not confirmed. Expected installed version 1.1.0; observed worker 1.0.5."
                ))
    }

    @Test func progressPhasesReachTheCardWhileTheUpdateIsInFlight() async throws {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)
        store.serverInfoChanged(try serverInfo())
        let queue = StatusQueue([status(pid: 10), status(pid: 11, version: "1.1.0")])
        client.on(DaemonGetStatusRequest.self) { _ in await queue.next() }
        let started = Gate()
        let release = Gate()
        client.on(DaemonUpdateRequest.self) { request in
            await started.open()
            await release.wait()
            return DaemonUpdateRequest.Response(
                requestId: request.requestId, success: true, error: nil,
                previousVersion: "1.0.0", newVersion: "1.1.0")
        }

        let task = Task { await store.updateDaemon() }
        await started.wait()
        #expect(store.daemonUpdate == .updating(.starting))

        let progress = Data(
            #"{"type":"session","message":{"type":"daemon.update.progress","payload":{"requestId":"settings_daemon_update_srv_1","phase":"downloading"}}}"#
                .utf8)
        store.handle(messageType: "daemon.update.progress", raw: progress)
        #expect(store.daemonUpdate == .updating(.downloading))

        await release.open()
        await task.value
        #expect(store.daemonUpdate == .complete(workerVersion: "1.1.0"))
    }

    @Test func desktopManagedDaemonsAreGated() async throws {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)
        store.serverInfoChanged(try serverInfo(desktopManaged: true))

        #expect(store.supportsSelfUpdate)
        #expect(store.desktopManaged)

        await store.updateDaemon()

        #expect(store.daemonUpdate == .idle)
        #expect(client.requests(DaemonUpdateRequest.self).isEmpty)
    }

    /// The daemon drops the socket while it restarts, so a lost status read is expected and must
    /// keep polling. Upstream: "a lost restart acknowledgment can still confirm the replacement"
    /// (`daemon-lifecycle.test.ts`).
    @Test func lostStatusReadsDuringRestartAreRetried() async throws {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)
        store.serverInfoChanged(try serverInfo())
        let script = StatusScript([
            .success(status(pid: 10)),
            .failure(.disconnected),
            .failure(.timeout),
            .success(status(pid: 11, version: "1.1.0")),
        ])
        client.on(DaemonGetStatusRequest.self) { _ in try await script.next() }
        client.on(DaemonUpdateRequest.self) { request in
            DaemonUpdateRequest.Response(
                requestId: request.requestId, success: true, error: nil,
                previousVersion: "1.0.0", newVersion: "1.1.0")
        }

        await store.updateDaemon()

        #expect(store.daemonUpdate == .complete(workerVersion: "1.1.0"))
        #expect(client.requests(DaemonGetStatusRequest.self).count == 4)
    }

    /// A different daemon answering is not the restarted worker; it must abort at once rather
    /// than keep polling. Upstream: "a different responder fails confirmation immediately"
    /// (`daemon-lifecycle.test.ts`).
    @Test func aDifferentDaemonIdentityFailsConfirmationImmediately() async throws {
        let client = FakeDaemonClient()
        let store = HostSettingsStore(client: client)
        store.serverInfoChanged(try serverInfo())
        let script = StatusScript([
            .success(status(pid: 10)),
            .success(
                .init(requestId: "status", serverId: "srv_2", version: "1.1.0", pid: 11)),
        ])
        client.on(DaemonGetStatusRequest.self) { _ in try await script.next() }
        client.on(DaemonUpdateRequest.self) { request in
            DaemonUpdateRequest.Response(
                requestId: request.requestId, success: true, error: nil,
                previousVersion: "1.0.0", newVersion: "1.1.0")
        }

        await store.updateDaemon()

        #expect(
            store.daemonUpdate
                == .failed(
                    title: "Update failed",
                    message:
                        "Package installed; replacement worker version was not confirmed. Daemon identity changed."
                ))
        // The previous read plus exactly one poll: the identity change stopped the loop.
        #expect(client.requests(DaemonGetStatusRequest.self).count == 2)
    }
}

/// Answers successive status reads from a script; the last step repeats if polled again.
private actor StatusScript {
    private var steps: [Result<DaemonGetStatusRequest.Response, ConnectionError>]

    init(_ steps: [Result<DaemonGetStatusRequest.Response, ConnectionError>]) {
        self.steps = steps
    }

    func next() throws -> DaemonGetStatusRequest.Response {
        if steps.count > 1 { return try steps.removeFirst().get() }
        return try steps[0].get()
    }
}

/// Answers successive status reads in order, repeating the last one if polled again.
private actor StatusQueue {
    private var responses: [DaemonGetStatusRequest.Response]

    init(_ responses: [DaemonGetStatusRequest.Response]) {
        self.responses = responses
    }

    func next() -> DaemonGetStatusRequest.Response {
        if responses.count > 1 { return responses.removeFirst() }
        return responses[0]
    }
}
