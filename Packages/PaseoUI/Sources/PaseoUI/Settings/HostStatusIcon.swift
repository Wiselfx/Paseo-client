#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// A host's resolved device icon in its identity colour with a small connection-status dot at the
/// bottom-right and a knockout ring matching the surface behind it. Upstream `HostStatusIcon`
/// (`hosts/host-status-icon.tsx`, b6220fd9c6): the user sees which host is selected and whether it
/// is reachable, without a second generic dot.
struct HostStatusIcon: View {
    /// The status dot's colour kind, split out so the mapping is testable without a view.
    enum Dot: Equatable {
        case online
        case connecting
        case offline

        init(_ status: HostConnectionStatus) {
            switch status {
            case .online: self = .online
            case .connecting: self = .connecting
            case .offline: self = .offline
            }
        }

        /// Upstream's status tokens, the same family `HostStatusDot` paints.
        var color: Color {
            switch self {
            case .online: Palette.successInk
            case .connecting: Palette.warning
            case .offline: Palette.failureInk
            }
        }

        /// Read by VoiceOver; the state is never carried by colour alone.
        var label: String {
            switch self {
            case .online: "Online"
            case .connecting: "Connecting"
            case .offline: "Offline"
            }
        }
    }

    var appearance: HostAppearance = HostAppearance()
    var detectedMachineKind: String? = nil
    let status: HostConnectionStatus
    var size: GlyphSize = .small
    /// The surface behind the icon: the dot's ring matches it so the badge blends in.
    var knockout: Color = Palette.background

    private var dot: Dot { Dot(status) }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            HostIconGlyph(
                icon: appearance.resolvedIcon(detectedMachineKind: detectedMachineKind),
                color: appearance.color, size: size)
            Circle()
                .fill(dot.color)
                .frame(width: 7, height: 7)
                .overlay(Circle().strokeBorder(knockout, lineWidth: 1))
                .offset(x: 2, y: 2)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(dot.label)
    }
}
#endif
