#if canImport(UIKit)
import CoreGraphics
import Foundation

/// Settings → General → Layout → Content width: how wide chat, the composer and Markdown
/// previews read.
///
/// Upstream stores one string: a preset ("default", "wide", "full") or a numeric px width
/// (`ContentWidthPreset | number`, use-settings/storage.ts). The numeric form is clamped to
/// 600...4000 by the legacy schema, and `resolveContentMaxWidth` maps default to 820, wide to
/// 1200 and full to no cap.
public enum ClaudeContentWidth {
    public enum Preset: String, CaseIterable, Sendable {
        case standard = "default"
        case wide
        case full

        public var label: String {
            switch self {
            case .standard: "Default"
            case .wide: "Wide"
            case .full: "Full"
            }
        }
    }

    public static let storageKey = "paseo.contentWidth"
    public static let defaultRaw = Preset.standard.rawValue
    public static let defaultMaxWidth: CGFloat = 820
    public static let wideMaxWidth: CGFloat = 1200
    public static let minimumCustom = 600
    public static let maximumCustom = 4000

    public static func clampCustom(_ value: Int) -> Int {
        min(max(value, minimumCustom), maximumCustom)
    }

    /// The numeric width a raw value names, or nil for a preset. A malformed raw value names no
    /// custom width.
    public static func customWidth(_ raw: String) -> Int? {
        guard let value = Int(raw) else { return nil }
        return clampCustom(value)
    }

    /// The reading column's cap in points; nil means no cap (`full`). Presets and the clamped
    /// custom width resolve like `resolveContentMaxWidth`.
    public static func maxWidth(_ raw: String) -> CGFloat? {
        if let preset = Preset(rawValue: raw) {
            switch preset {
            case .standard: return defaultMaxWidth
            case .wide: return wideMaxWidth
            case .full: return nil
            }
        }
        if let width = customWidth(raw) { return CGFloat(width) }
        return defaultMaxWidth
    }

    /// The hint under the row: the generic description, or the committed custom width (upstream's
    /// `contentWidthCustom`, "Custom width · {{width}} px").
    public static func hint(_ raw: String) -> String {
        if let width = customWidth(raw) {
            return "Custom width · \(width) px"
        }
        return "Width of chat, composer, and Markdown previews"
    }
}
#endif
