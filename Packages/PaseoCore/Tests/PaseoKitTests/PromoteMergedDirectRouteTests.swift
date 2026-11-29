import PaseoKit
import Testing

/// ST11: removing a relay route promotes the merged direct route, but the daemon's identity
/// must survive (upstream `removeConnection` leaves the profile's `serverId`), so re-pairing the
/// relay later reuses the same saved host instead of adding a second row for one daemon.
@Suite struct PromoteMergedDirectRouteTests {
    private func relayHost() -> SavedHost {
        var host = SavedHost(
            label: "mac", url: "wss://relay.example/ws", serverID: "srv_ABC",
            daemonPublicKeyB64: "key", relayEndpoint: "relay.example:443", relayUseTLS: true)
        host.directURL = "ws://192.0.2.10:6767/ws"
        return host
    }

    @Test func relayRemovalKeepsTheDaemonIdentity() {
        var host = relayHost()
        #expect(host.connections.count == 2)

        host.promoteMergedDirectRoute()

        #expect(!host.isRelay)
        #expect(host.url == "ws://192.0.2.10:6767/ws")
        #expect(host.directURL == nil)
        #expect(host.serverID == nil)
        #expect(host.directServerID == "srv_ABC")
        #expect(host.daemonServerID == "srv_ABC")
        #expect(host.daemonPublicKeyB64 == nil)
        #expect(host.relayEndpoint == nil)
        #expect(host.relayUseTLS == nil)
        #expect(host.connections.map(\.kind) == [.direct])
    }

    @Test func promotedRowStillNamesTheSameDaemonAsANewRelayRow() {
        var promoted = relayHost()
        promoted.promoteMergedDirectRoute()
        let rePaired = SavedHost(
            label: "mac", url: "wss://relay.example/ws", serverID: "srv_ABC",
            daemonPublicKeyB64: "key", relayEndpoint: "relay.example:443", relayUseTLS: true)

        // Without the preserved identity the two rows would not be seen as one daemon and
        // `mergeDuplicates` could never fold them on re-pairing.
        #expect(SavedHostDuplicates.serverIDs([promoted, rePaired]) == ["srv_ABC"])
    }

    @Test func aRowWithoutAMergedDirectRouteIsUnchanged() {
        var host = SavedHost(label: "mac", url: "ws://192.0.2.10:6767/ws")

        host.promoteMergedDirectRoute()

        #expect(host.url == "ws://192.0.2.10:6767/ws")
        #expect(host.directServerID == nil)
    }
}
