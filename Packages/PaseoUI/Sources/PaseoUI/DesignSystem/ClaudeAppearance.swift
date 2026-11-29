import SwiftUI

/// The app's appearance choice, persisted as its raw value.
///
/// Upstream offers System, Light, Dark and five dark variants (`zinc`, `midnight`, `claude`,
/// `ghostty`, Pure black) from one ordered catalog
/// (`packages/app/src/styles/theme.ts:THEME_OPTIONS`); `System` is the default and leads the
/// picker. Plugin themes are deferred on iOS, so only the built-in choices are here.
public enum ClaudeAppearance: String, CaseIterable, Sendable {
    case system = "System", light = "Light", dark = "Dark"
    case zinc = "Zinc", midnight = "Midnight", claude = "Claude", ghostty = "Ghostty"
    case pureBlack = "Pure black"

    public static let storageKey = "paseo.appearance"

    /// The picker's order: System first, as upstream's default, then the rest of the catalog.
    public static let pickerOrder: [ClaudeAppearance] = [
        .system, .light, .dark, .zinc, .midnight, .claude, .ghostty, .pureBlack,
    ]

    /// The scheme the device should render; every variant except Light is a dark scheme.
    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark, .zinc, .midnight, .claude, .ghostty, .pureBlack: .dark
        }
    }

    /// True when the pure-black palette should render. `RootView` publishes it through the
    /// `\.pureBlack` trait, so a switch redraws live.
    public var isPureBlack: Bool { self == .pureBlack }
}
