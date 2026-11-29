import Foundation
import PaseoProtocol

/// A host's identity hue, or none.
///
/// Upstream `HostColor` is `"none" | IdentityColorName` (`packages/app/src/hosts/appearance.ts`).
/// The ten names and their order come from the shared identity palette, which is also what
/// workspace labels use (`WorkspaceLabelColor`). The order is the picker order, not a ranking:
/// upstream marks it load-bearing because deriving a stored identity indexes into it.
public enum HostColor: String, CaseIterable, Codable, Sendable, Hashable, Identifiable {
    case none
    case violet
    case sky
    case emerald
    case orange
    case pink
    case indigo
    case teal
    case red
    case amber
    case blue

    public var id: String { rawValue }

    /// The shared identity hue this names, if any. `.none` has no hue and renders muted.
    public var identityColor: WorkspaceLabelColor? {
        self == .none ? nil : WorkspaceLabelColor(rawValue)
    }
}
