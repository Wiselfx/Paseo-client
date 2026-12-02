import Foundation
import PaseoKit
import PaseoProtocol
import Testing

/// Foregrounding replaces a connect attempt that has been stalled for 3 s, and skips the backoff
/// without inflating it. Upstream: `daemon-client-core.ts` `ensureConnected({ verify })` and
/// `FOREGROUND_STALE_CONNECT_MS` (839d45103b).
@Suite(.timeLimit(.minutes(2))) struct ForegroundReconnectTests {
    /// A foreground nudge while the handshake is younger than the stale threshold leaves it alone.
    /// The threshold is far longer than the test, so a loaded runner cannot make the attempt look
    /// stale before the nudge arrives.
    @Test func youngHandshakeIsLeftOnForeground() async throws {
        var configuration = testConfiguration(helloTimeout: .seconds(30))
        configuration.foregroundStaleConnect = .seconds(30)
        let factory = FakeTransportFactory()
        let connection = makeConnection(factory: factory, configuration: configuration)

        let first = Task { try? await connection.connect() }
        try await waitUntil {
            factory.count == 1
                && factory.transports[0].outbound.contains { $0.contains("hello") }
        }

        connection.reconnectNow()
        try await Task.sleep(for: .milliseconds(20))
        #expect(factory.count == 1)
        #expect(!factory.transports[0].isClosedByClient)

        connection.disconnect()
        _ = await first.value
    }

    @Test func staleHandshakeIsReplacedOnForeground() async throws {
        var configuration = testConfiguration(helloTimeout: .seconds(30))
        // Older than the threshold as soon as the test looks, so runner load cannot change the
        // verdict.
        configuration.foregroundStaleConnect = .milliseconds(1)
        let factory = FakeTransportFactory()
        let connection = makeConnection(factory: factory, configuration: configuration)
        let states = StateLog()
        _ = states.start(connection.states)

        let first = Task { try? await connection.connect() }
        try await waitUntil {
            factory.count == 1
                && factory.transports[0].outbound.contains { $0.contains("hello") }
        }
        try await Task.sleep(for: .milliseconds(10))

        connection.reconnectNow()
        try await waitUntil { factory.count == 2 }
        #expect(factory.transports[0].isClosedByClient)

        // The replacement connects, and the retired attempt cannot move state afterwards.
        let info = try serverInfoFixture()
        let serverInfoText = try fixtureText("server_info")
        factory.transports[1].push(text: serverInfoText)
        try await waitForLoggedState(.connected(info), in: states)
        _ = await first.value
        #expect(
            !states.states.contains { state in
                if case .failed = state { return true }
                return false
            })
        connection.disconnect()
    }

    @Test func foregroundWithoutAnAttemptDoesNothing() async throws {
        let factory = FakeTransportFactory()
        let connection = makeConnection(factory: factory)
        connection.reconnectNow()
        try await Task.sleep(for: .milliseconds(30))
        #expect(factory.count == 0)
    }

    /// A replacement handshake that fails for a retryable reason goes back to the reconnect
    /// loop instead of parking the connection in `.failed`.
    @Test func aFailedForegroundReplacementKeepsReconnecting() async throws {
        var configuration = testConfiguration(
            helloTimeout: .seconds(30), reconnectBaseDelay: .milliseconds(400),
            reconnectMaxDelay: .milliseconds(400))
        configuration.foregroundStaleConnect = .milliseconds(50)
        let factory = FakeTransportFactory()
        let connection = makeConnection(factory: factory, configuration: configuration)
        let states = StateLog()
        _ = states.start(connection.states)

        let first = Task { try? await connection.connect() }
        try await waitUntil {
            factory.count == 1
                && factory.transports[0].outbound.contains { $0.contains("hello") }
        }
        try await Task.sleep(for: .milliseconds(80))

        connection.reconnectNow()
        try await waitUntil { factory.count == 2 }

        // The replacement is refused like a dropped socket, not a terminal auth failure.
        factory.transports[1].serverClose(code: 1006, reason: "still gone")
        try await waitUntil { reconnectingAttempts(states).count >= 2 }
        #expect(
            !states.states.contains { state in
                if case .failed = state { return true }
                return false
            })
        _ = await first.value
        connection.disconnect()
    }

    /// A foreground nudge during the backoff retries at once, and the next failure starts from
    /// attempt 1 again instead of doubling.
    @Test func foregroundNudgeResetsBackoffAttempt() async throws {
        var configuration = testConfiguration(
            reconnectBaseDelay: .milliseconds(400), reconnectMaxDelay: .milliseconds(400))
        configuration.foregroundStaleConnect = .seconds(1)
        let factory = FakeTransportFactory()
        let connection = makeConnection(factory: factory, configuration: configuration)
        let states = StateLog()
        _ = states.start(connection.states)

        let connected = Task { try? await connection.connect() }
        try await waitUntil { factory.count == 1 }
        let info = try serverInfoFixture()
        let serverInfoText = try fixtureText("server_info")
        factory.transports[0].push(text: serverInfoText)
        try await waitForLoggedState(.connected(info), in: states)
        _ = await connected.value

        factory.transports[0].serverClose(code: 1006, reason: "network gone")
        try await waitUntil { reconnectingAttempts(states).count == 1 }
        #expect(reconnectingAttempts(states) == [1])

        connection.reconnectNow()
        try await waitUntil { factory.count == 2 }

        factory.transports[1].serverClose(code: 1006, reason: "still gone")
        try await waitUntil { reconnectingAttempts(states).count == 2 }
        #expect(reconnectingAttempts(states) == [1, 1])
        connection.disconnect()
    }

    private func reconnectingAttempts(_ log: StateLog) -> [Int] {
        log.states.compactMap { state in
            if case .reconnecting(let attempt, _) = state { return attempt }
            return nil
        }
    }

    private func serverInfoFixture() throws -> ServerInfo {
        try JSONDecoder().decode(
            SessionPayloadEnvelope<ServerInfo>.self,
            from: Data(try fixtureText("server_info").utf8)
        ).payload
    }
}
