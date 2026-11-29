#if canImport(UIKit)
import CoreGraphics
import Foundation

/// Settings → General → Fonts → Interface size: the rendered base of the interface type ramp.
///
/// Upstream stores a numeric px size for native (`defaultUiBaseFontSize(isNative)` = 15, bounds
/// 10...21, `MIN_UI_BASE_FONT_SIZE` / `MAX_UI_BASE_FONT_SIZE`, use-settings/storage.ts) and scales
/// every authored theme size by `size / base`. `Typography` applies the same ratio to the role
/// sizes `Font.paseo(_:)` draws with. Prose keeps its own sizes and its own Content size setting,
/// so this scales the interface, not Markdown prose.
public enum ClaudeInterfaceSize {
    public static let storageKey = "paseo.uiBaseFontSize"
    /// Upstream's native default (`defaultUiBaseFontSize(true)`).
    public static let defaultSize = 15
    public static let minimum = 10
    public static let maximum = 21

    public static func clamp(_ value: Int) -> Int {
        min(max(value, minimum), maximum)
    }

    /// The stored size, clamped. A missing or malformed value falls back to the native default,
    /// like upstream's zod `.catch(...)`.
    public static func current(_ defaults: UserDefaults = .standard) -> Int {
        clamp(defaults.object(forKey: storageKey) as? Int ?? defaultSize)
    }

    /// The multiplier the interface type ramp applies. 1 at the default size.
    public static func scale(_ defaults: UserDefaults = .standard) -> CGFloat {
        CGFloat(current(defaults)) / CGFloat(defaultSize)
    }
}
#endif
