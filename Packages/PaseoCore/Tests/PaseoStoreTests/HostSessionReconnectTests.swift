import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// HostSession forwards a foreground nudge while the socket is still connecting, so a handshake
/// stalled in the background is replaced instead of waiting out its timeout (839d45103b).
@Suite(.timeLimit(.minutes(2))) @MainActor
struct HostSessionReconnectTests {
    /// A socket that accepts the hello and never answers it, like an OS that blocked the network.
    private final class SilentTransport: WebSocketTransport, @unchecked Sendable {
        private let lock = NSLock()
        private var closed = false
        private var waiter: CheckedContinuation<WebSocketFrame, any Error>?

        var isClosed: Bool { lock.withLock { closed } }

        func send(text: String) async throws {
            if lock.withLock({ closed }) {
                throw WebSocketClosed(code: 1000, reason: "closed")
            }
        }

        func send(binary: Data) async throws {}

        func receive() async throws -> WebSocketFrame {
            try await withCheckedThrowingContinuation { continuation in
                let immediate = lock.withLock { () -> Bool in
                    if closed {
                        continuation.resume(
                            throwing: WebSocketClosed(code: 1000, reason: "closed"))
                        return true
                    }
                    waiter = continuation
                    return false
                }
                _ = immediate
            }
        }

        func close(code: Int) {
            let pending = lock.withLock { () -> CheckedContinuation<WebSocketFrame, any Error>? in
                closed = true
                let pending = waiter
                waiter = nil
                return pending
            }
            pending?.resume(throwing: WebSocketClosed(code: code, reason: "client closed"))
        }
    }

    private final class Factory: @unchecked Sendable {
        private let lock = NSLock()
        private var transports: [SilentTransport] = []

        var count: Int { lock.withLock { transports.count } }
        var closedCount: Int { lock.withLock { transports.count(where: \.isClosed) } }

        func make() -> WebSocketTransportFactory {
            { [self] _ in
                let transport = SilentTransport()
                lock.withLock { transports.append(transport) }
                return transport
            }
        }
    }

    @Test func forwardsForegroundToAStalledHandshake() async throws {
        var configuration = DaemonConnection.Configuration()
        configuration.helloTimeout = .seconds(30)
        configuration.foregroundStaleConnect = .milliseconds(50)
        configuration.pingInterval = .seconds(30)
        configuration.idleTimeout = .seconds(30)
        let factory = Factory()
        let endpoint = try #require(DaemonEndpoint(host: "127.0.0.1", credential: nil))
        let connection = DaemonConnection(
            endpoint: endpoint, clientId: "test", appVersion: nil,
            configuration: configuration, transportFactory: factory.make())
        let session = HostSession(client: connection)
        await session.start()

        let connecting = Task { try? await connection.connect() }
        try await waitUntil("the session sees .connecting") {
            if case .connecting = session.connection { return true }
            return false
        }
        try await Task.sleep(for: .milliseconds(80))

        session.reconnectNow()
        try await waitUntil("a replacement transport") { factory.count == 2 }
        #expect(factory.closedCount == 1)

        _ = await connecting.value
        connection.disconnect()
    }

    private func waitUntil(
        _ description: String, timeout: Duration = .seconds(3), _ condition: () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        Issue.record("timed out waiting for \(description)")
    }
}
