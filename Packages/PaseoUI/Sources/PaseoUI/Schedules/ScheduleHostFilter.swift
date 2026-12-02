#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The Schedules screen's host filter: "All hosts" plus every connected daemon. Upstream hides
/// it unless more than one host is connected (`schedules-screen.tsx` `showHostFilter`), and the
/// screen only builds it in that case. `nil` means "All hosts".
struct ScheduleHostFilter: View {
    let hosts: [SchedulesHost]
    @Binding var selection: String?

    private var selectedHost: SchedulesHost? {
        guard let selection else { return nil }
        return hosts.first { $0.id == selection }
    }

    private var selectedLabel: String { selectedHost?.label ?? "All hosts" }

    var body: some View {
        let host = selectedHost
        let glyph = HostSelectorGlyph(
            selection: host?.id, status: host?.connectionStatus ?? .offline)
        Menu {
            Picker("Filter by host", selection: $selection) {
                Label { Text("All hosts") } icon: { Image(systemName: "server.rack") }
                    .tag(Optional<String>.none)
                ForEach(hosts) { entry in
                    // A UIKit-backed menu renders a row's title and image, not an arbitrary
                    // view: a custom status-dot icon would be dropped. State the status in words
                    // and lead with the host's SF Symbol; the trigger keeps the full
                    // `HostStatusIcon` (b6220fd9c6).
                    Label {
                        Text(
                            verbatim:
                                "\(entry.label), \(entry.connectionStatus.label.lowercased())")
                    } icon: {
                        Image(
                            systemName: entry.appearance.resolvedIcon(
                                detectedMachineKind: entry.detectedMachineKind
                            ).symbolName)
                    }
                    .tag(Optional<String>.some(entry.id))
                }
            }
        } label: {
            HStack(spacing: Space.xs) {
                switch glyph {
                case .allHostsRack:
                    Image(systemName: "server.rack")
                        .font(.glyph(.small))
                        .foregroundStyle(Palette.secondaryInk)
                        .accessibilityHidden(true)
                case .host:
                    if let host {
                        HostStatusIcon(
                            appearance: host.appearance,
                            detectedMachineKind: host.detectedMachineKind,
                            status: host.connectionStatus, knockout: Palette.chip)
                    }
                }
                Text(selectedLabel)
                    .font(.paseo(.footnote, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.glyph(.small, weight: .semibold))
                    .foregroundStyle(Palette.tertiaryInk)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Space.md)
            .frame(minHeight: 44)
            .background(Palette.chip, in: .capsule)
            .contentShape(.capsule)
        }
        .accessibilityLabel(
            host.map { "Filter: \($0.label), \($0.connectionStatus.label)" }
                ?? "Filter: All hosts")
        .accessibilityIdentifier("schedules.hostFilter")
    }
}
#endif
