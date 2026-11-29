#if canImport(UIKit)
import SwiftUI

/// The Schedules screen's host filter: "All hosts" plus every connected daemon. Upstream hides
/// it unless more than one host is connected (`schedules-screen.tsx` `showHostFilter`), and the
/// screen only builds it in that case. `nil` means "All hosts".
struct ScheduleHostFilter: View {
    let hosts: [SchedulesHost]
    @Binding var selection: String?

    private var selectedLabel: String {
        guard let selection, let host = hosts.first(where: { $0.id == selection }) else {
            return "All hosts"
        }
        return host.label
    }

    private var isAllHosts: Bool {
        guard let selection else { return true }
        return !hosts.contains { $0.id == selection }
    }

    var body: some View {
        Menu {
            Picker("Filter by host", selection: $selection) {
                Text("All hosts").tag(Optional<String>.none)
                ForEach(hosts) { host in
                    Text(host.label).tag(Optional<String>.some(host.id))
                }
            }
        } label: {
            HStack(spacing: Space.xs) {
                Image(systemName: isAllHosts ? "server.rack" : "circle.fill")
                    .font(.glyph(.small))
                    .foregroundStyle(Palette.secondaryInk)
                    .accessibilityHidden(true)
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
        .accessibilityLabel("Filter: \(selectedLabel)")
        .accessibilityIdentifier("schedules.hostFilter")
    }
}
#endif
