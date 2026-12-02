import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// The create-time palette is always sent (additive), while the live `palette` input is gated on
/// `terminal-palette-ownership` (daemon v0.18.0, absent from 0.17.4). d9497fb1e4.
@Suite(.timeLimit(.minutes(2))) @MainActor
struct TerminalPaletteStoreTests {
    private let colors = TerminalDefaultColors(
        foreground: "#101010", background: "#FCFCFB", cursor: "#202020")

    private nonisolated static func serverInfo(palette: Bool) throws -> ServerInfo {
        try JSONDecoder().decode(
            ServerInfo.self,
            from: Data(
                #"{"serverId":"host","features":{"terminal-palette-ownership":\#(palette)}}"#
                    .utf8))
    }

    private nonisolated static func created() throws -> CreateTerminalRequest.Response {
        try JSONDecoder().decode(
            SessionPayloadEnvelope<CreateTerminalRequest.Response>.self,
            from: Data(
                #"{"type":"session","message":{"type":"create_terminal_response","payload":{"requestId":"r","terminal":{"id":"t1","name":"shell"}}}}"#
                    .utf8)
        ).payload
    }

    @Test func capabilitiesReadThePaletteFlag() async throws {
        let store = TerminalsStore(client: FakeDaemonClient())
        await store.handle(connection: .connected(try Self.serverInfo(palette: false)))
        #expect(!store.capabilities.paletteOwnership)

        await store.handle(connection: .connected(try Self.serverInfo(palette: true)))
        #expect(store.capabilities.paletteOwnership)
    }

    @Test func createAlwaysCarriesThePalette() async throws {
        let client = FakeDaemonClient()
        let colors = self.colors
        client.onCreateTerminal { request in
            #expect(request.defaultColors == colors)
            return try Self.created()
        }
        let store = TerminalsStore(client: client)
        // Not gated: the field is additive, so even an old host gets it and strips it.
        await store.handle(connection: .connected(try Self.serverInfo(palette: false)))

        _ = await store.createTerminal(
            in: "w", cwd: "/w", defaultColors: colors)

        let request = try #require(client.requests(CreateTerminalRequest.self).first)
        #expect(request.defaultColors == colors)
    }

    @Test func profileCreateCarriesThePalette() async throws {
        let client = FakeDaemonClient()
        let colors = self.colors
        client.onCreateTerminal { request in
            #expect(request.command == "claude")
            #expect(request.defaultColors == colors)
            return try Self.created()
        }
        let store = TerminalsStore(client: client)
        await store.handle(connection: .connected(try Self.serverInfo(palette: false)))

        _ = await store.createTerminal(
            profile: TerminalProfile(id: "claude", name: "Claude Code", command: "claude"),
            in: "w", cwd: "/w", defaultColors: colors)

        let request = try #require(client.requests(CreateTerminalRequest.self).first)
        #expect(request.defaultColors == colors)
    }

    @Test func paletteInputIsOnlySentWhenTheHostSupportsIt() async throws {
        let client = FakeDaemonClient()
        let store = TerminalsStore(client: client)
        await store.handle(connection: .connected(try Self.serverInfo(palette: false)))

        store.sendPalette(colors, intent: .claim, to: "t1")
        try await Task.sleep(for: .milliseconds(30))
        #expect(client.messages.isEmpty)

        await store.handle(connection: .connected(try Self.serverInfo(palette: true)))
        #expect(store.isConnected)
        store.sendPalette(colors, intent: .claim, to: "t1")
        #expect(await eventually { !client.messages.isEmpty })

        let input = try #require(client.messages.compactMap { $0 as? TerminalInput }.first)
        #expect(input.terminalId == "t1")
        guard case .palette(let sentColors, let intent) = input.message else {
            Issue.record("expected a palette message")
            return
        }
        #expect(sentColors == colors)
        #expect(intent == .claim)
    }
}
