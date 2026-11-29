#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Display names and glyphs for the host-appearance pickers. The raw stored values stay in
/// PaseoKit; only the presentation lives here. Upstream's i18n block is
/// `settings.host.appearance` (`i18n/resources/en.ts`), and its glyph set is
/// `hosts/host-icon-glyph.tsx`.
extension HostIcon {
    var symbolName: String {
        switch self {
        case .server: "server"
        case .laptop: "laptopcomputer"
        case .desktop: "display"
        case .mini: "macmini"
        case .workstation: "desktopcomputer"
        case .cloud: "cloud"
        case .container: "shippingbox"
        case .board: "cpu"
        case .terminal: "terminal"
        }
    }

    var displayName: String {
        switch self {
        case .server: "Server"
        case .laptop: "Laptop"
        case .desktop: "Desktop"
        case .mini: "Mini"
        case .workstation: "Workstation"
        case .cloud: "Cloud"
        case .container: "Container"
        case .board: "Single-board PC"
        case .terminal: "Terminal"
        }
    }
}

extension HostColor {
    var displayName: String {
        switch self {
        case .none: "Default"
        case .violet: "Violet"
        case .sky: "Sky"
        case .emerald: "Emerald"
        case .orange: "Orange"
        case .pink: "Pink"
        case .indigo: "Indigo"
        case .teal: "Teal"
        case .red: "Red"
        case .amber: "Amber"
        case .blue: "Blue"
        }
    }

    /// The identity fill, or clear for `.none`. Shares the label palette's table so a host and
    /// a workspace label with the same hue can never drift apart.
    var hostFill: Color {
        guard let identityColor else { return .clear }
        return labelFill(identityColor)
    }

    /// The hue lightened or darkened for text and glyphs on the current scheme. `.none` uses
    /// the same muted ink the sidebar reserves for secondary facts.
    func hostForeground(scheme: ColorScheme) -> Color {
        guard let identityColor else { return Palette.secondaryInk }
        return labelForeground(identityColor, scheme: scheme)
    }
}

extension HostBadgeDisplay {
    var displayName: String {
        switch self {
        case .name: "Name"
        case .icon: "Icon only"
        case .hidden: "Hidden"
        }
    }
}
#endif
