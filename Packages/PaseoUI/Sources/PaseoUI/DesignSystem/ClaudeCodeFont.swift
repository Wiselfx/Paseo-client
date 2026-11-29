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

    /// Trims; an explicit empty string means "system default". Rejects an over-long name, control
    /// characters, the punctuation upstream rejects (`;{}<>` anywhere, `()[]/*` outside quotes) and
    /// an unmatched quote or trailing escape. Returns `nil` when the value must be rejected, so the
    /// field can restore the committed one, and `current()` then treats a persisted bad value as
    /// empty (upstream `sanitizeFontFamily`).
    public static func sanitized(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return "" }
        if trimmed.count > maximumLength { return nil }
        if trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            return nil
        }
        if trimmed.contains(where: { ";{}<>".contains($0) }) { return nil }
        let rejected: Set<Character> = ["(", ")", "[", "]", "/", "*"]
        var quote: Character?
        var escaped = false
        for character in trimmed {
            if escaped {
                escaped = false
            } else if character == "\\" {
                escaped = true
            } else if let current = quote {
                if character == current { quote = nil }
            } else if character == "'" || character == "\"" {
                quote = character
            } else if rejected.contains(character) {
                return nil
            }
        }
        guard quote == nil, !escaped else { return nil }
        return trimmed
    }
}
#endif
