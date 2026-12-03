import Foundation
import PaseoStore
import Testing

@testable import PaseoUI

/// 0b5b9b5111: the three confirmation kinds and their exact copy and rows.
@Suite struct HostConfirmationSheetModelTests {
    private func offer(keySeed: UInt8 = 1) -> ConnectionOffer {
        let key = [UInt8](repeating: keySeed, count: 32)
        return ConnectionOffer(
            serverID: "srv_fixture",
            daemonPublicKeyB64: Data(key).base64EncodedString(),
            daemonPublicKey: key,
            relayEndpoint: "relay.example.test:443", relayUseTLS: true)
    }

    @Test func newHostShowsHostFingerprintAndRelay() {
        let model = HostConfirmationSheetModel(offer: offer(), kind: .newHost)
        #expect(model.title == "Connect to this host?")
        #expect(
            model.description
                == "This host will be able to run code in this app and reach your other connected hosts. Only connect if you recognize it.")
        #expect(model.rows.map(\.label) == ["Host", "Key fingerprint", "Relay"])
        #expect(model.rows.first?.value == "srv_fixture")
        #expect(model.note == nil)
        #expect(model.primaryTitle == "Connect")
        #expect(!model.isDestructive)
    }

    @Test func changedConnectionShowsTheSavedHostLabel() {
        let model = HostConfirmationSheetModel(
            offer: offer(), kind: .changedConnection(savedLabel: "Studio"))
        #expect(model.title == "Connect to this host?")
        #expect(
            model.description
                == "This link changes how you connect to this host. The host will be able to run code in this app and reach your other connected hosts. Only connect if you recognize it.")
        #expect(model.rows.map(\.label) == ["Saved host", "Key fingerprint", "Relay"])
        #expect(model.rows.first?.value == "Studio (srv_fixture)")
        #expect(model.note == nil)
        #expect(model.primaryTitle == "Connect")
        #expect(!model.isDestructive)
    }

    @Test func keyChangedShowsBothFingerprintsAndTheDestructiveAction() {
        let model = HostConfirmationSheetModel(
            offer: offer(),
            kind: .keyChanged(
                savedLabel: "Studio",
                savedKeyFingerprint: HostConfirmation.keyFingerprint(
                    Data([UInt8](repeating: 9, count: 32)).base64EncodedString())))
        #expect(model.title == "Host identity changed")
        #expect(
            model.description
                == "This link uses the same host ID as “Studio”, but a different encryption key. This happens if you reset Paseo on that machine, or if someone is trying to impersonate your host.")
        #expect(model.rows.map(\.label) == ["Saved host", "Saved key", "New key", "Relay"])
        #expect(model.rows.first?.value == "Studio (srv_fixture)")
        #expect(model.rows[1].id == "savedKey")
        #expect(model.rows[2].id == "newKey")
        #expect(
            model.note
                == "Replacing the identity clears any saved password for this host. Only continue if you reset this host yourself.")
        #expect(model.primaryTitle == "Replace host identity")
        #expect(model.isDestructive)
    }

    @Test func savedHostShowsTheIdAloneWhenTheLabelIsTheId() {
        let model = HostConfirmationSheetModel(
            offer: offer(), kind: .changedConnection(savedLabel: "srv_fixture"))
        #expect(model.rows.first?.value == "srv_fixture")
    }
}
