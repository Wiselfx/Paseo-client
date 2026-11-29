import Foundation

/// A host's device glyph. `HostAppearance.icon` stores the raw name (`String?`) so an icon
/// written by a newer build survives a downgrade; this enum is the set the picker offers.
/// Upstream `HOST_ICONS` (`packages/app/src/hosts/appearance.ts`).
public enum HostIcon: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case server
    case laptop
    case desktop
    case mini
    case workstation
    case cloud
    case container
    case board
    case terminal

    public var id: String { rawValue }

    /// The icon an untouched host and an unknown detected kind fall back to.
    public static let fallback: HostIcon = .server
}
