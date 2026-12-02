#if canImport(UIKit)
import PaseoStore

/// What the pairing confirmation says for a link, upstream `host-confirmation-sheet.tsx`.
/// A value type so the three kinds' copy and rows are testable without a view.
public struct HostConfirmationSheetModel: Equatable {
    /// One label/value row of the confirmation card.
    public struct Row: Identifiable, Equatable {
        public let id: String
        public let label: String
        public let value: String

        init(id: String, label: String, value: String) {
            self.id = id
            self.label = label
            self.value = value
        }
    }

    public let title: String
    public let description: String
    public let rows: [Row]
    /// Extra note below the card; only the changed-key case warns about the saved password.
    public let note: String?
    public let primaryTitle: String
    /// True for "Replace host identity": the primary action is destructive.
    public let isDestructive: Bool

    public init(offer: ConnectionOffer, kind: HostConfirmationKind) {
        let newKey = HostConfirmation.keyFingerprint(offer.daemonPublicKeyB64)
        switch kind {
        case .newHost:
            title = "Connect to this host?"
            description =
                "This host will be able to run code in this app and reach your other connected hosts. Only connect if you recognize it."
            rows = [
                Row(id: "host", label: "Host", value: offer.serverID),
                Row(id: "fingerprint", label: "Key fingerprint", value: newKey),
                Row(id: "relay", label: "Relay", value: offer.relayEndpoint),
            ]
            note = nil
            primaryTitle = "Connect"
            isDestructive = false
        case .changedConnection(let savedLabel):
            title = "Connect to this host?"
            description =
                "This link changes how you connect to this host. The host will be able to run code in this app and reach your other connected hosts. Only connect if you recognize it."
            rows = [
                Row(
                    id: "savedHost", label: "Saved host",
                    value: Self.savedHost(savedLabel, serverID: offer.serverID)),
                Row(id: "fingerprint", label: "Key fingerprint", value: newKey),
                Row(id: "relay", label: "Relay", value: offer.relayEndpoint),
            ]
            note = nil
            primaryTitle = "Connect"
            isDestructive = false
        case .keyChanged(let savedLabel, let savedKeyFingerprint):
            title = "Host identity changed"
            description =
                "This link uses the same host ID as “\(savedLabel)”, but a different encryption key. This happens if you reset Paseo on that machine, or if someone is trying to impersonate your host."
            rows = [
                Row(
                    id: "savedHost", label: "Saved host",
                    value: Self.savedHost(savedLabel, serverID: offer.serverID)),
                Row(id: "savedKey", label: "Saved key", value: savedKeyFingerprint),
                Row(id: "newKey", label: "New key", value: newKey),
                Row(id: "relay", label: "Relay", value: offer.relayEndpoint),
            ]
            note =
                "Replacing the identity clears any saved password for this host. Only continue if you reset this host yourself."
            primaryTitle = "Replace host identity"
            isDestructive = true
        }
    }

    /// `label (serverId)`, or just the id when the saved label is the id itself.
    private static func savedHost(_ label: String, serverID: String) -> String {
        label == serverID ? serverID : "\(label) (\(serverID))"
    }
}
#endif
