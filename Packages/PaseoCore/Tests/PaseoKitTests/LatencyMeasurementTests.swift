import Foundation
import PaseoFixtures
import PaseoKit
import PaseoProtocol
import Testing

/// ST11: `DaemonConnection.measureLatency` mirrors upstream's ping/pong measurement — the next
/// pong resolves every waiting probe, and a probe that never hears one returns nil without
/// touching the connection.
@Suite struct LatencyMeasurementTests {
    @Test func aPongResolvesTheMeasurement() async throws {
        let factory = FakeTransportFactory()
        let connection = makeConnection(factory: factory)
        let connectTask = Task { try await connection.connect() }
        try await waitUntil { factory.count == 1 && factory.transports[0].outbound.count >= 1 }
        let transport = try #require(factory.transports.first)
        transport.push(text: try fixtureText("server_info"))
        _ = try await awaitValue(connectTask)

        let measurement = Task { await connection.measureLatency(timeout: .seconds(1)) }
        try await waitUntil {
            transport.outbound.contains { $0.contains(#""type":"ping""#) }
        }
        transport.push(text: #"{"type":"pong"}"#)

        let latency = await measurement.value
        #expect(latency != nil)
        #expect((latency ?? -1) >= 0)
    }

    @Test func noPongReturnsNilAfterTheTimeout() async throws {
        let factory = FakeTransportFactory()
        let connection = makeConnection(factory: factory)
        let connectTask = Task { try await connection.connect() }
        try await waitUntil { factory.count == 1 && factory.transports[0].outbound.count >= 1 }
        let transport = try #require(factory.transports.first)
        transport.push(text: try fixtureText("server_info"))
        _ = try await awaitValue(connectTask)

        let latency = await connection.measureLatency(timeout: .milliseconds(50))
        #expect(latency == nil)
    }
}
