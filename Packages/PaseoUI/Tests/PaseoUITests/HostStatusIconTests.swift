import PaseoStore
import Testing

@testable import PaseoUI

/// b6220fd9c6: the host selector's icon and status dot.
@Suite struct HostStatusIconTests {
    @Test func connectionStatusMapsToTheDotKind() {
        #expect(HostStatusIcon.Dot(.online) == .online)
        #expect(HostStatusIcon.Dot(.connecting) == .connecting)
        #expect(HostStatusIcon.Dot(.offline) == .offline)
    }

    @Test func theDotLabelsNameTheStateForVoiceOver() {
        #expect(HostStatusIcon.Dot(.online).label == "Online")
        #expect(HostStatusIcon.Dot(.connecting).label == "Connecting")
        #expect(HostStatusIcon.Dot(.offline).label == "Offline")
    }

    @Test func allHostsKeepsTheRackGlyph() {
        #expect(HostSelectorGlyph(selection: nil, status: .online) == .allHostsRack)
        #expect(HostSelectorGlyph(selection: "saved-1", status: .online) == .host(.online))
        #expect(
            HostSelectorGlyph(selection: "saved-1", status: .connecting) == .host(.connecting))
    }

    @Test func aHostWithoutASavedAppearanceResolvesTheDefaultIcon() {
        #expect(HostAppearance().resolvedIcon() == .fallback)
        // A daemon-reported machine kind still resolves when the host saves no icon.
        #expect(HostAppearance().resolvedIcon(detectedMachineKind: "laptop") == .laptop)
    }
}
