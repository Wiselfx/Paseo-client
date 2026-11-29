import Foundation
import PaseoKit
import Testing

/// Host appearance mirrors upstream `hosts/appearance.test.ts`: tolerant stored values, an icon
/// name preserved for forward compatibility, and runtime resolution of the icon and badge.
@Suite struct HostAppearanceTests {
    @Test func defaultIsUncolouredWithRuntimeDefaults() {
        let appearance = HostAppearance()
        #expect(appearance.color == .none)
        #expect(appearance.icon == nil)
        #expect(appearance.badgeDisplay == nil)
        #expect(appearance.resolvedIcon() == .server)
        #expect(appearance.resolvedBadgeDisplay(isLocalHost: false) == .name)
        #expect(appearance.resolvedBadgeDisplay(isLocalHost: true) == .hidden)

        // An untouched record must not gain an icon key: older builds read the object strictly.
        guard let data = try? JSONEncoder().encode(appearance),
            let raw = try? JSONSerialization.jsonObject(with: data),
            let object = raw as? [String: Any]
        else {
            Issue.record("appearance did not encode as a JSON object")
            return
        }
        #expect(object["icon"] == nil)
    }

    @Test func decodeIsTolerantOfUnknownValues() throws {
        let json = #"{"color":"chartreuse","icon":"  spaceship  ","badgeDisplay":"loud"}"#
        let appearance = try JSONDecoder().decode(HostAppearance.self, from: Data(json.utf8))
        #expect(appearance.color == .none)
        #expect(appearance.badgeDisplay == nil)
        // Unknown icon names survive on disk and fall back only when rendered.
        #expect(appearance.icon == "spaceship")
        #expect(appearance.chosenIcon == nil)
        #expect(appearance.resolvedIcon() == .server)
        #expect(appearance.resolvedIcon(detectedMachineKind: "laptop") == .laptop)

        // An entirely malformed appearance decodes as the default rather than throwing.
        let broken = try JSONDecoder().decode(HostAppearance.self, from: Data("[1,2]".utf8))
        #expect(broken == HostAppearance())
    }

    @Test func explicitIconBeatsAutoDetection() {
        let chosen = HostAppearance(icon: "workstation")
        #expect(chosen.resolvedIcon(detectedMachineKind: "laptop") == .workstation)
        #expect(HostAppearance(icon: "workstation").chosenIcon == .workstation)
        #expect(HostAppearance(icon: "future-kind").chosenIcon == nil)
        #expect(HostAppearance.normalizeIcon("  container  ") == .container)
        #expect(HostAppearance.normalizeIcon("   ") == nil)
    }

    @Test func explicitBadgeDisplayBeatsTheDefault() {
        let iconOnly = HostAppearance(badgeDisplay: .icon)
        #expect(iconOnly.resolvedBadgeDisplay(isLocalHost: true) == .icon)
        #expect(iconOnly.resolvedBadgeDisplay(isLocalHost: false) == .icon)
        #expect(HostAppearance(badgeDisplay: .hidden).resolvedBadgeDisplay() == .hidden)
    }

    @Test func savedHostRoundTripsAppearanceAndLegacyBlobsDefaultIt() throws {
        let json = #"""
        [{"id":"11111111-1111-1111-1111-111111111111","label":"mac","url":"ws://192.0.2.1:6767/ws"}]
        """#
        let legacy = try JSONDecoder().decode([SavedHost].self, from: Data(json.utf8))
        let host = try #require(legacy.first)
        #expect(host.appearance == HostAppearance())

        var styled = host
        styled.appearance = HostAppearance(color: .teal, icon: "laptop", badgeDisplay: .icon)
        let data = try JSONEncoder().encode(styled)
        let back = try JSONDecoder().decode(SavedHost.self, from: data)
        #expect(back.appearance == styled.appearance)
        #expect(back.appearance.resolvedIcon() == .laptop)
    }

    @Test func mergeKeepsAnUntouchedRelayRowFromResettingTheDirectRowsChoices() {
        let relay = SavedHost(
            label: "srv_fixture", url: "wss://relay:443/ws", serverID: "srv_fixture")
        var direct = SavedHost(label: "mac", url: "ws://192.0.2.1:6767/ws")
        direct.appearance = HostAppearance(color: .teal, icon: "laptop", badgeDisplay: .hidden)
        #expect(SavedHostMerge.merge(direct: direct, into: relay).appearance == direct.appearance)

        var styledRelay = relay
        styledRelay.appearance = HostAppearance(color: .red)
        #expect(
            SavedHostMerge.merge(direct: direct, into: styledRelay).appearance
                == HostAppearance(color: .red))
    }
}
