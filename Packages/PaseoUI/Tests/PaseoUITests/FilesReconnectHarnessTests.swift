#if canImport(UIKit)
import Foundation
import PaseoKit
import PaseoProtocol
import SwiftUI
import UIKit
import XCTest

@testable import PaseoStore
@testable import PaseoUI

/// Hosts the real Files page while the host is away, then brings the host back and checks that the
/// listing appears without any interaction. Upstream: `file-explorer-pane.tsx` (ab5e1d6fcb).
///
/// A measurement, not a pass/fail of the app: it writes what it saw to `HARNESS_OUT` so the CI job
/// keeps a report. It fails only when the harness itself cannot run.
@MainActor
final class FilesReconnectHarnessTests: XCTestCase {
    private final class Client: DaemonClient, @unchecked Sendable {
        struct Unanswered: Error { let request: String }

        let events: AsyncStream<DaemonEvent>
        let states: AsyncStream<ConnectionState>
        private let eventsContinuation: AsyncStream<DaemonEvent>.Continuation
        private let statesContinuation: AsyncStream<ConnectionState>.Continuation
        private let lock = NSLock()
        private var count = 0
        private var shouldFail = true

        init() {
            let eventStream = AsyncStream<DaemonEvent>.makeStream()
            events = eventStream.stream
            eventsContinuation = eventStream.continuation
            let stateStream = AsyncStream<ConnectionState>.makeStream()
            states = stateStream.stream
            statesContinuation = stateStream.continuation
        }

        var requests: Int { lock.withLock { count } }

        func failNextRequest() {
            lock.withLock { shouldFail = true }
        }

        func send<R: PaseoRequest>(_ request: R, timeout: Duration) async throws -> R.Response {
            guard let request = request as? FileExplorerRequest else {
                throw Unanswered(request: R.type)
            }
            let fail = lock.withLock {
                count += 1
                return shouldFail
            }
            if fail {
                lock.withLock { shouldFail = false }
                throw ConnectionError.disconnected
            }
            let directory = try JSONDecoder().decode(
                FileExplorerDirectory.self,
                from: Data(
                    #"{"path":".","entries":[{"name":"reconnected.txt","path":"reconnected.txt","kind":"file","size":2,"modifiedAt":"2026-01-01T00:00:00Z"}]}"#
                        .utf8))
            let response = FileExplorerRequest.Response(
                requestId: request.requestId, cwd: request.cwd, path: request.path ?? ".",
                mode: request.mode, directory: directory, file: nil, error: nil)
            guard let typed = response as? R.Response else {
                throw Unanswered(request: R.type)
            }
            return typed
        }

        func initiate<R: PaseoRequest>(
            _ request: R, timeout: Duration
        ) async throws -> InitiatedResponse<R> {
            InitiatedResponse(requestId: request.requestId) {
                try await self.send(request, timeout: timeout)
            }
        }

        func sendWithoutTimeout<R: PaseoRequest>(_ request: R) async throws -> R.Response {
            try await send(request, timeout: .seconds(3600))
        }

        func send<M: PaseoOutboundMessage>(_ message: M) async throws {}
        func send(binary: Data) async throws {}
    }

    private struct Screen: View {
        let checkout: CheckoutStore
        let filter: WorkspaceFileFilter

        var body: some View {
            NavigationStack {
                WorkspaceFilesDirectoryList(
                    checkout: checkout, relPath: "", filter: filter,
                    onBack: nil, onOpenDirectory: { _ in }, onOpenFile: { _ in })
            }
        }
    }

    func testListingAppearsAfterReconnect() async throws {
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("files-reconnect-harness")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        let info = try JSONDecoder().decode(
            ServerInfo.self, from: Data(#"{"serverId":"harness-host"}"#.utf8))
        let workspace = try JSONDecoder().decode(
            WorkspaceDescriptor.self,
            from: Data(
                #"""
                {"id":"ws","projectId":"p","projectDisplayName":"P","projectRootPath":"/w",
                 "projectKind":"git","workspaceKind":"local_checkout","name":"w",
                 "status":"done","scripts":[]}
                """#.utf8))
        let gate = ConnectionGate()
        gate.update(.connected(info))
        let client = Client()
        let checkout = CheckoutStore(
            workspace: workspace, client: client, binaryFileReads: nil, connection: gate)
        let filter = WorkspaceFileFilter()

        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let host = UIHostingController(rootView: Screen(checkout: checkout, filter: filter))
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.frame = window.bounds
        host.view.layoutIfNeeded()

        // The first listing is answered with `.disconnected`, as a request caught by a drop is.
        try await waitUntil("the first request") { client.requests == 1 }
        try await waitUntil("the failed listing") {
            if case .failed = checkout.files.phase { return true }
            return false
        }

        // The host returns. Nothing is tapped: the page's task is keyed on the connection, so the
        // generation change retries the listing by itself.
        gate.update(.reconnecting(attempt: 1, lastError: .transport("harness drop")))
        gate.update(.connected(info))
        try await waitUntil("the reloaded listing") {
            client.requests == 2 && checkout.files.phase == .ready
        }
        try await Task.sleep(for: .milliseconds(100))
        host.view.layoutIfNeeded()

        let entries = checkout.files.entries.map(\.name)
        let passed = entries == ["reconnected.txt"] && client.requests == 2
        let report = """
            # Files reconnect harness

            - Hosted: the real `WorkspaceFilesDirectoryList` in a 393x852 window.
            - First listing: failed with `Disconnected.` while the host was away.
            - Reconnect: the connection generation changed with no user interaction.
            - Requests sent: \(client.requests) (expected 2: the failed one and one retry).
            - Entries after reconnect: \(entries.isEmpty ? "(none)" : entries.joined(separator: ", ")).
            - Phase: \(checkout.files.phase).
            - Result: \(passed ? "PASS — the listing appeared without interaction" : "FAIL").

            Not simulated: the actual network transport and a real drop mid-request; the fake
            answers the first request with `ConnectionError.disconnected`.
            """
        try report.write(
            toFile: (outDirectory as NSString).appendingPathComponent("report.md"),
            atomically: true, encoding: .utf8)
        let json = """
            {"scenario":"files-reconnect","requests":\(client.requests),
             "entries":\(entries.count),"passed":\(passed)}
            """
        try json.write(
            toFile: (outDirectory as NSString).appendingPathComponent("report.json"),
            atomically: true, encoding: .utf8)

        XCTAssertTrue(passed, "the Files listing did not appear after reconnect")
    }

    private func waitUntil(
        _ description: String, timeout: Duration = .seconds(5), _ condition: () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(20))
        }
        throw NSError(
            domain: "FilesReconnectHarness", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "timed out waiting for \(description)"])
    }
}
#endif
