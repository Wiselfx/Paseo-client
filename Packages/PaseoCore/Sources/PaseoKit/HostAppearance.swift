import Foundation

/// Per-device host presentation: the identity hue, the device glyph and the sidebar badge.
///
/// Two upstream compatibility rules are load-bearing:
/// - `icon` is a raw optional string, not `HostIcon?`. An icon written by a newer build stays on
///   disk and falls back at render time instead of being dropped or rejected (`appearance.ts`).
/// - `badgeDisplay` is nil while untouched, so runtime defaults (name for a remote host) apply.
///
/// Decoding is deliberately tolerant: a corrupt or unknown appearance becomes the default rather
/// than failing the whole saved-host record. Upstream `normalizeStoredHostAppearance`.
public struct HostAppearance: Codable, Sendable, Equatable, Hashable {
    public var color: HostColor
    /// The chosen icon's raw name; nil means Auto. Kept as a string for forward compatibility.
    public var icon: String?
    /// The explicit badge choice; nil means the runtime default.
    public var badgeDisplay: HostBadgeDisplay?

    public init(
        color: HostColor = .none,
        icon: String? = nil,
        badgeDisplay: HostBadgeDisplay? = nil
    ) {
        self.color = color
        self.icon = Self.normalizedIconName(icon)
        self.badgeDisplay = badgeDisplay
    }

    /// The known icon the user chose, or nil for Auto and for an unknown stored name.
    public var chosenIcon: HostIcon? { Self.normalizeIcon(icon) }

    /// Upstream `normalizeDetectedHostIcon`: trim, then accept only a known name.
    public static func normalizeIcon(_ value: String?) -> HostIcon? {
        guard let name = normalizedIconName(value) else { return nil }
        return HostIcon(rawValue: name)
    }

    /// The glyph to draw: the user's explicit icon, else the daemon's detected machine kind,
    /// else the server fallback. Upstream `resolveHostIcon`.
    public func resolvedIcon(detectedMachineKind: String? = nil) -> HostIcon {
        Self.normalizeIcon(icon) ?? Self.normalizeIcon(detectedMachineKind) ?? .fallback
    }

    /// What the sidebar should draw. An explicit choice always wins; an untouched remote host
    /// shows its name, and an untouched local host stays quiet. This native app has no local
    /// daemon (upstream's desktop-only concept), so callers pass `isLocalHost: false`.
    /// Upstream `resolveHostBadgeDisplay`.
    public func resolvedBadgeDisplay(isLocalHost: Bool = false) -> HostBadgeDisplay {
        badgeDisplay ?? (isLocalHost ? .hidden : .name)
    }

    private static func normalizedIconName(_ value: String?) -> String? {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        else { return nil }
        return trimmed
    }

    private enum CodingKeys: String, CodingKey {
        case color
        case icon
        case badgeDisplay
    }

    public init(from decoder: Decoder) throws {
        guard let container = try? decoder.container(keyedBy: CodingKeys.self) else {
            // Not even an object: keep the host, fall back to the pre-feature look.
            color = .none
            icon = nil
            badgeDisplay = nil
            return
        }
        // `decode` plus `try?` flattens "missing, null, unknown, or wrong type" to nil.
        color = (try? container.decode(HostColor.self, forKey: .color)) ?? .none
        // Preserve the raw string, known or not; render-time resolution decides what to draw.
        let rawIcon: String? = try? container.decode(String.self, forKey: .icon)
        icon = Self.normalizedIconName(rawIcon)
        badgeDisplay = try? container.decode(HostBadgeDisplay.self, forKey: .badgeDisplay)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(color, forKey: .color)
        // Omitted while untouched so records stay byte-compatible with older builds.
        if let icon { try container.encode(icon, forKey: .icon) }
        try container.encode(badgeDisplay, forKey: .badgeDisplay)
    }
}
