import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// Files, the file viewer, Skills and the Add-project folder browser must wait for a host that is
/// still connecting, and reload a failed read once when the host returns.
/// Upstream: `file-explorer-pane.tsx`, `file-explorer/filter/internal/results.tsx`,
/// `use-agent-skills.ts`, `add-project-flow/searches.ts` (ab5e1d6fcb).
@Suite(.timeLimit(.minutes(2))) @MainActor
struct FilesReconnectTests {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        var value: Int { lock.withLock { count } }

        @discardableResult
        func increment() -> Int {
            lock.withLock {
                count += 1
                return count
            }
        }
    }

    private func waitUntil(
        _ description: String, _ condition: () -> Bool
    ) async throws {
        for _ in 0..<300 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("timed out waiting for \(description)")
    }

    private nonisolated static func workspace() throws -> WorkspaceDescriptor {
        try JSONDecoder().decode(
            WorkspaceDescriptor.self,
            from: Data(
                #"""
                {"id":"ws","projectId":"p","projectDisplayName":"P","projectRootPath":"/w",
                 "projectKind":"git","workspaceKind":"local_checkout","name":"w",
                 "status":"done","scripts":[]}
                """#.utf8))
    }

    private nonisolated static func serverInfo() throws -> ServerInfo {
        try JSONDecoder().decode(
            ServerInfo.self, from: Data(#"{"serverId":"host"}"#.utf8))
    }

    private nonisolated static func serverInfo(skillManagement: Bool) throws -> ServerInfo {
        try JSONDecoder().decode(
            ServerInfo.self,
            from: Data(
                #"{"serverId":"host","features":{"skillManagement":\#(skillManagement)}}"#.utf8))
    }

    private nonisolated static func directory(
        path: String, names: [String], directories: [String] = []
    ) throws -> FileExplorerDirectory {
        let files = names.map {
            #"{"name":"\#($0)","path":"\#($0)","kind":"file","size":1,"modifiedAt":"2026-01-01T00:00:00Z"}"#
        }
        let folders = directories.map {
            #"{"name":"\#($0)","path":"\#($0)","kind":"directory","size":0,"modifiedAt":"2026-01-01T00:00:00Z"}"#
        }
        let entries = (folders + files).joined(separator: ",")
        return try JSONDecoder().decode(
            FileExplorerDirectory.self,
            from: Data(#"{"path":"\#(path)","entries":[\#(entries)]}"#.utf8))
    }

    private nonisolated static func response(
        _ request: FileExplorerRequest, names: [String] = ["a.txt"],
        directories: [String] = []
    ) throws -> FileExplorerRequest.Response {
        let path = request.path ?? "."
        return FileExplorerRequest.Response(
            requestId: request.requestId, cwd: request.cwd, path: path, mode: request.mode,
            directory: try directory(path: path, names: names, directories: directories),
            file: nil, error: nil)
    }

    // MARK: Files

    /// A listing started while the host is reconnecting sends nothing and waits; the connect
    /// resumes it, and the page's re-keyed task shares that flight instead of sending a second
    /// request. Exactly one request lands.
    @Test func listWaitsForTheHostInsteadOfFailing() async throws {
        let gate = ConnectionGate()
        gate.update(.reconnecting(attempt: 1, lastError: .transport("offline")))
        let client = FakeDaemonClient()
        let calls = Counter()
        let release = Gate()
        client.on(FileExplorerRequest.self) { request in
            calls.increment()
            await release.wait()
            return try Self.response(request)
        }
        let files = WorkspaceFiles(cwd: "/w", client: client, connection: gate)

        let task = Task { await files.list() }
        try await Task.sleep(for: .milliseconds(40))
        #expect(calls.value == 0)
        #expect(files.phase == .loading)

        gate.update(.connected(try Self.serverInfo()))
        try await waitUntil("the first request") { calls.value == 1 }

        // The page's `.task(id: connectionGeneration)` starts again before the waiting load has
        // answered. It must join the in-flight load rather than send a second request.
        let rekeyed = Task { await files.list() }
        try await Task.sleep(for: .milliseconds(20))
        #expect(calls.value == 1)

        await release.open()
        _ = await task.value
        _ = await rekeyed.value
        #expect(calls.value == 1)
        #expect(files.phase == .ready)
        #expect(files.entries.map(\.name) == ["a.txt"])
    }

    /// A Files page that goes away while its listing waits for the host cancels the flight
    /// instead of leaving it parked on the connection gate.
    @Test func cancellingTheLastWaiterCancelsAWaitingList() async throws {
        let gate = ConnectionGate()
        gate.update(.reconnecting(attempt: 1, lastError: .transport("offline")))
        let client = FakeDaemonClient()
        let files = WorkspaceFiles(cwd: "/w", client: client, connection: gate)

        let task = Task { await files.list() }
        try await Task.sleep(for: .milliseconds(40))
        #expect(files.phase == .loading)

        task.cancel()
        _ = await task.value
        try await waitUntil("the cancelled listing to settle") { files.phase == .idle }
        #expect(client.requests(FileExplorerRequest.self).isEmpty)
    }

    /// Two callers share a waiting flight; one leaving keeps it alive for the other, and exactly
    /// one request still lands.
    @Test func cancellingOneWaiterKeepsASharedListFlight() async throws {
        let gate = ConnectionGate()
        gate.update(.reconnecting(attempt: 1, lastError: .transport("offline")))
        let client = FakeDaemonClient()
        let calls = Counter()
        client.on(FileExplorerRequest.self) { request in
            calls.increment()
            return try Self.response(request)
        }
        let files = WorkspaceFiles(cwd: "/w", client: client, connection: gate)

        let first = Task { await files.list() }
        try await Task.sleep(for: .milliseconds(40))
        let second = Task { await files.list() }
        try await Task.sleep(for: .milliseconds(20))

        first.cancel()
        try await Task.sleep(for: .milliseconds(40))
        #expect(files.phase == .loading)
        #expect(calls.value == 0)

        gate.update(.connected(try Self.serverInfo()))
        _ = await second.value
        _ = await first.value
        #expect(calls.value == 1)
        #expect(files.phase == .ready)
        #expect(files.entries.map(\.name) == ["a.txt"])
    }

    /// A viewer that goes away while its read waits for the host cancels the flight too.
    @Test func cancellingAWaitingReadCancelsTheFlight() async throws {
        let gate = ConnectionGate()
        gate.update(.connecting)
        let client = FakeDaemonClient()
        let files = WorkspaceFiles(cwd: "/w", client: client, connection: gate)

        let task = Task { await files.read("a.txt") }
        try await Task.sleep(for: .milliseconds(40))
        #expect(files.phase == .loading)

        task.cancel()
        await task.value
        try await waitUntil("the cancelled read to settle") { files.phase == .idle }
        #expect(client.requests(FileExplorerRequest.self).isEmpty)
    }

    /// A read that failed with `.disconnected` reloads exactly once when the connection comes
    /// back, and unrelated states do not make it ask again.
    @Test func failedListingReloadsOncePerConnection() async throws {
        let gate = ConnectionGate()
        gate.update(.connected(try Self.serverInfo()))
        let client = FakeDaemonClient()
        let calls = Counter()
        client.on(FileExplorerRequest.self) { request in
            if calls.increment() == 1 { throw ConnectionError.disconnected }
            return try Self.response(request, names: ["reconnected.txt"])
        }
        let files = WorkspaceFiles(cwd: "/w", client: client, connection: gate)

        _ = await files.list()
        #expect(calls.value == 1)
        guard case .failed = files.phase else {
            Issue.record("expected the first listing to fail")
            return
        }

        // A non-connected state is not a reason to reload.
        gate.update(.reconnecting(attempt: 1, lastError: .transport("flap")))
        await files.resyncIfNeeded()
        #expect(calls.value == 1)

        gate.update(.connected(try Self.serverInfo()))
        await files.resyncIfNeeded()
        #expect(calls.value == 2)
        #expect(files.phase == .ready)
        #expect(files.entries.map(\.name) == ["reconnected.txt"])

        // The same connection generation never reloads twice.
        await files.resyncIfNeeded()
        #expect(calls.value == 2)

        // The page reappearing in the same generation reuses the answer; refresh forces one.
        _ = await files.list()
        #expect(calls.value == 2)
        _ = await files.list(force: true)
        #expect(calls.value == 3)
    }

    /// A request that fails because the socket dropped is retried after the reconnect that
    /// happened while it was in flight, even though the connection generation already moved on.
    @Test func failedDuringReconnectReloadsOnTheNewGeneration() async throws {
        let info = try Self.serverInfo()
        let gate = ConnectionGate()
        gate.update(.connected(info))
        let client = FakeDaemonClient()
        let calls = Counter()
        let reloaded = try Self.serverInfo()
        client.on(FileExplorerRequest.self) { request in
            if calls.increment() == 1 {
                await MainActor.run {
                    gate.update(.reconnecting(attempt: 1, lastError: .transport("drop")))
                    gate.update(.connected(reloaded))
                }
                throw ConnectionError.disconnected
            }
            return try Self.response(request, names: ["after.txt"])
        }
        let files = WorkspaceFiles(cwd: "/w", client: client, connection: gate)

        _ = await files.list()
        #expect(calls.value == 1)
        guard case .failed = files.phase else {
            Issue.record("expected the dropped listing to fail")
            return
        }

        await files.resyncIfNeeded()
        #expect(calls.value == 2)
        #expect(files.phase == .ready)
        #expect(files.entries.map(\.name) == ["after.txt"])
    }

    /// The viewer's read path has the same gate, and a read re-keyed by the reconnect shares the
    /// waiting flight: exactly one request.
    @Test func viewerReadWaitsForTheHost() async throws {
        let gate = ConnectionGate()
        gate.update(.connecting)
        let client = FakeDaemonClient()
        let calls = Counter()
        let release = Gate()
        client.on(FileExplorerRequest.self) { request in
            calls.increment()
            await release.wait()
            return FileExplorerRequest.Response(
                requestId: request.requestId, cwd: request.cwd, path: request.path ?? "a.txt",
                mode: request.mode, directory: nil,
                file: try JSONDecoder().decode(
                    FileExplorerFile.self,
                    from: Data(
                        #"{"path":"a.txt","kind":"text","encoding":"utf-8","content":"hi","size":2,"modifiedAt":"2026-01-01T00:00:00Z"}"#
                            .utf8)),
                error: nil)
        }
        let files = WorkspaceFiles(cwd: "/w", client: client, connection: gate)

        let task = Task { await files.read("a.txt") }
        try await Task.sleep(for: .milliseconds(40))
        #expect(calls.value == 0)

        gate.update(.connected(try Self.serverInfo()))
        try await waitUntil("the first read") { calls.value == 1 }

        let rekeyed = Task { await files.read("a.txt") }
        try await Task.sleep(for: .milliseconds(20))
        #expect(calls.value == 1)

        await release.open()
        await task.value
        await rekeyed.value
        #expect(calls.value == 1)
        #expect(files.phase == .ready)
        #expect(files.file?.path == "a.txt")
    }

    /// The session's reconnect resync is the hook that brings an open Files page back.
    @Test func hostSessionResyncReloadsOpenFiles() async throws {
        let client = FakeDaemonClient()
        let calls = Counter()
        client.on(FileExplorerRequest.self) { request in
            if calls.increment() == 1 { throw ConnectionError.disconnected }
            return try Self.response(request, names: ["after-reconnect.txt"])
        }
        client.on(FetchAgentsRequest.self) { request in
            try JSONDecoder().decode(
                FetchAgentsRequest.Response.self,
                from: Data(
                    #"{"requestId":"\#(request.requestId)","entries":[]}"#.utf8))
        }
        let session = HostSession(client: client)
        await session.start()
        let info = try Self.serverInfo()
        client.push(.connected(info))
        try await waitUntil("the first connection") {
            if case .connected = session.connection { return true }
            return false
        }

        let checkout = session.checkout(for: try Self.workspace())
        _ = await checkout.files.list()
        #expect(calls.value == 1)
        guard case .failed = checkout.files.phase else {
            Issue.record("expected the offline listing to fail")
            return
        }

        client.push(.reconnecting(attempt: 1, lastError: .transport("flap")))
        try await waitUntil("the reconnect") {
            if case .reconnecting = session.connection { return true }
            return false
        }
        client.push(.connected(info))
        // The request is counted when it is made; wait for its answer to be applied too.
        try await waitUntil("the files reload") {
            calls.value == 2 && checkout.files.phase == .ready
        }
        #expect(checkout.files.phase == .ready)
        #expect(checkout.files.entries.map(\.name) == ["after-reconnect.txt"])
    }

    // MARK: Skills

    @Test func skillsWaitForTheHostAndReloadOnce() async throws {
        let gate = ConnectionGate()
        gate.update(.connecting)
        let client = FakeDaemonClient()
        client.on(AgentSkillsGetStatusRequest.self) { _ in
            try JSONDecoder().decode(
                AgentSkillsStatusResponse.self,
                from: Data(#"{"requestId":"1","state":"up-to-date","ops":[]}"#.utf8))
        }
        let store = AgentSkillsStore(client: client, connection: gate)
        store.serverInfoChanged(try Self.serverInfo(skillManagement: true))

        let task = Task { await store.load() }
        try await Task.sleep(for: .milliseconds(40))
        #expect(client.requests(AgentSkillsGetStatusRequest.self).isEmpty)

        gate.update(.connected(try Self.serverInfo(skillManagement: true)))
        await task.value
        #expect(client.requests(AgentSkillsGetStatusRequest.self).count == 1)
        #expect(store.phase == .ready)

        await store.reloadAfterReconnect()
        #expect(client.requests(AgentSkillsGetStatusRequest.self).count == 1)
    }

    /// A reload asked for while the previous connection's load is still in flight starts the new
    /// request instead of being skipped; the superseded answer never overwrites the fresh status.
    @Test func reconnectReloadSupersedesAnInFlightSkillsLoad() async throws {
        let info = try Self.serverInfo()
        let gate = ConnectionGate()
        gate.update(.connected(info))
        let client = FakeDaemonClient()
        let calls = Counter()
        let release = Gate()
        client.on(AgentSkillsGetStatusRequest.self) { _ in
            if calls.increment() == 1 { await release.wait() }
            return try JSONDecoder().decode(
                AgentSkillsStatusResponse.self,
                from: Data(#"{"requestId":"1","state":"up-to-date","ops":[]}"#.utf8))
        }
        let store = AgentSkillsStore(client: client, connection: gate)
        store.serverInfoChanged(try Self.serverInfo(skillManagement: true))

        let first = Task { await store.load() }
        try await waitUntil("the first skills request") { calls.value == 1 }

        gate.update(.reconnecting(attempt: 1, lastError: .transport("drop")))
        gate.update(.connected(info))
        await store.reloadAfterReconnect()
        #expect(calls.value == 2)
        #expect(store.phase == .ready)

        // Let the superseded request answer: it must not overwrite the fresh status.
        await release.open()
        await first.value
        #expect(calls.value == 2)
        #expect(store.phase == .ready)
    }

    @Test func failedSkillsReloadOncePerConnection() async throws {
        let gate = ConnectionGate()
        gate.update(.connected(try Self.serverInfo()))
        let client = FakeDaemonClient()
        let calls = Counter()
        client.on(AgentSkillsGetStatusRequest.self) { _ in
            if calls.increment() == 1 { throw ConnectionError.disconnected }
            return try JSONDecoder().decode(
                AgentSkillsStatusResponse.self,
                from: Data(#"{"requestId":"1","state":"up-to-date","ops":[]}"#.utf8))
        }
        let store = AgentSkillsStore(client: client, connection: gate)
        store.serverInfoChanged(try Self.serverInfo(skillManagement: true))

        await store.load()
        #expect(calls.value == 1)

        gate.update(.reconnecting(attempt: 1, lastError: .transport("flap")))
        await store.reloadAfterReconnect()
        #expect(calls.value == 1)

        gate.update(.connected(try Self.serverInfo(skillManagement: true)))
        await store.reloadAfterReconnect()
        #expect(calls.value == 2)
        #expect(store.phase == .ready)

        await store.reloadAfterReconnect()
        #expect(calls.value == 2)
    }

    // MARK: Add-project folder browser

    @Test func folderBrowserWaitsForTheHost() async throws {
        let gate = ConnectionGate()
        gate.update(.reconnecting(attempt: 1, lastError: .transport("offline")))
        let client = FakeDaemonClient()
        let calls = Counter()
        client.on(FileExplorerRequest.self) { request in
            calls.increment()
            return try Self.response(request, names: [], directories: ["src"])
        }
        let directory = WorkspaceDirectory(client: client, connection: gate)

        let task = Task { try? await directory.listFolders(in: "/w") }
        try await Task.sleep(for: .milliseconds(40))
        #expect(calls.value == 0)

        gate.update(.connected(try Self.serverInfo()))
        let folders = await task.value
        #expect(calls.value == 1)
        #expect(folders == ["src"])
    }
}
