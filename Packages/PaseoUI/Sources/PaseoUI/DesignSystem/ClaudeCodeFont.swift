#if canImport(UIKit)
import Foundation

/// Settings → General → Fonts → Code font: a user-chosen family for code, diffs and terminal
/// output. Empty means the system monospaced face.
///
/// Upstream shows this row on native and hides only the interface-font row (`!isNative`,
/// appearance-section.tsx), so it is part of the phone settings page. Its CSS-oriented
/// punctuation rules do not apply on iOS: a family that the system cannot resolve falls back to
/// the system mono face at render time.
public enum ClaudeCodeFont {
    public static let storageKey = "paseo.codeFontFamily"
    public static let maximumLength = 200

    /// The stored family, sanitized. A malformed stored value is treated as the system default
    /// (upstream recovers persisted malformed values through its default path).
    public static func current(_ defaults: UserDefaults = .standard) -> String {
        sanitized(defaults.string(forKey: storageKey) ?? "") ?? ""
    }

    /// Trims; an explicit empty string means "system default". Rejects an over-long name and
    /// control characters (which no font name can contain and which would corrupt the string).
    /// Returns `nil` when the value must be rejected, so the field can restore the committed one.
    public static func sanitized(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        if trimmed.count > maximumLength { return nil }
        if trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return nil
        }
        return trimmed
    }
}
#endif
