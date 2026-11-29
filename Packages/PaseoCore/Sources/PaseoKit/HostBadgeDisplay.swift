import Foundation

/// How a host is drawn in a sidebar workspace row's meta line.
///
/// `HostAppearance.badgeDisplay` stores nil while the user has not chosen, so the runtime
/// default (name for a remote host) applies without baking that fact at write time. Upstream
/// `HostBadgeDisplay` (`packages/app/src/hosts/appearance.ts`).
public enum HostBadgeDisplay: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case name
    case icon
    case hidden

    public var id: String { rawValue }
}
