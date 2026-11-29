import Foundation

// RC11 — Mermaid can fetch external resources while *rendering*: image shapes
// (`A@{ img: "url" }`) construct an Image and await decode before any output sanitization
// runs, and CSS can pull `url()`/`@import`, so a prompt-injected diagram could exfiltrate
// data in a request URL. `securityLevel: "strict"` does not prevent this
// (mermaid-js/mermaid#7645). Mermaid 11.16 parses the shape metadata object with
// yaml.JSON_SCHEMA semantics, including aliases and explicit keys; matching those keys
// safely would require a real parser, so any `@{ ... }` shape-data construct is refused
// up front and the diagram falls back to its source code. Formatting-only `<br>` and `<i>`
// tags are common in generated labels and carry no resource-bearing attributes; all other
// tags (and entity-encoded text that could smuggle one) are refused.
//
// Port of upstream `app/src/components/markdown/fence/mermaid/source-policy.ts`.

/// Decides whether a mermaid source may be rendered at all. A refused source is shown as
/// code instead; the web view's CSP is a second layer, not the first.
public enum MermaidSourcePolicy {
    /// True when the source must not be rendered: it contains a construct that can fetch a
    /// resource, or its escape sequences cannot be validated (fail closed).
    public static func isUnsafe(_ source: String) -> Bool {
        if containsUnsafeConstruct(source) { return true }
        guard let normalized = normalized(source) else { return true }
        return containsUnsafeConstruct(normalized)
    }

    /// Upstream's denylist: shape data, `url()`, `@import`, `themeCSS`, entity-encoded text,
    /// and any HTML tag except the formatting-only `br` and `i`.
    private static let unsafePattern: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"@\s*\{|url\s*\(|@import\b|themeCSS|&#|<(?!\/?(?:br|i)\s*\/?>)[a-z!\/]"#,
        options: [.caseInsensitive])

    private static func containsUnsafeConstruct(_ text: String) -> Bool {
        guard let unsafePattern else { return true }
        return unsafePattern.firstMatch(
            in: text, range: NSRange(text.startIndex..<text.endIndex, in: text)) != nil
    }

    /// Labels can carry escaped text. Decode the escape forms we care about before running
    /// the denylist so disguised HTML still gets caught. The passes are sequential, as in
    /// upstream: a `\u{5c}` decodes to a backslash that the next pass can form an escape
    /// with, and the final pass strips quotes and backslashes from the decoded text.
    /// A malformed or out-of-range escape returns nil, and the caller refuses the source.
    private static func normalized(_ source: String) -> String? {
        guard let braces = decodingBraceEscapes(source),
            let shortUnicode = decodingShortEscapes(braces, marker: "u", width: 4),
            let shortHex = decodingShortEscapes(shortUnicode, marker: "x", width: 2)
        else { return nil }
        return strippingQuoting(shortHex)
    }

    /// `\u{1–6 hex digits}` → the code point. A value outside Unicode is refused.
    private static func decodingBraceEscapes(_ text: String) -> String? {
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        out.reserveCapacity(scalars.count)
        var index = 0
        while index < scalars.count {
            if scalars[index] == "\\", index + 2 < scalars.count,
                scalars[index + 1] == "u", scalars[index + 2] == "{"
            {
                var value: UInt32 = 0
                var digits = 0
                var cursor = index + 3
                while cursor < scalars.count, digits < 6,
                    let digit = hexValue(scalars[cursor])
                {
                    value = value << 4 | digit
                    digits += 1
                    cursor += 1
                }
                if digits > 0, cursor < scalars.count, scalars[cursor] == "}" {
                    guard let decoded = Unicode.Scalar(value) else { return nil }
                    out.append(decoded)
                    index = cursor + 1
                    continue
                }
            }
            out.append(scalars[index])
            index += 1
        }
        return String(out)
    }

    /// `\uXXXX` (width 4) or `\xXX` (width 2) → the code point, exactly that many hex
    /// digits. A lone surrogate has no Swift scalar: the source is refused (fail closed,
    /// where upstream would keep a lone UTF-16 code unit).
    private static func decodingShortEscapes(
        _ text: String, marker: Unicode.Scalar, width: Int
    ) -> String? {
        let scalars = Array(text.unicodeScalars)
        var out = String.UnicodeScalarView()
        out.reserveCapacity(scalars.count)
        var index = 0
        while index < scalars.count {
            if scalars[index] == "\\", index + 1 < scalars.count, scalars[index + 1] == marker,
                let value = fixedWidthHex(scalars, from: index + 2, count: width)
            {
                guard let decoded = Unicode.Scalar(value) else { return nil }
                out.append(decoded)
                index += 2 + width
                continue
            }
            out.append(scalars[index])
            index += 1
        }
        return String(out)
    }

    /// An exact-width run of hex digits, or nil when any position is not hex.
    private static func fixedWidthHex(
        _ scalars: [Unicode.Scalar], from start: Int, count: Int
    ) -> UInt32? {
        var value: UInt32 = 0
        for offset in 0..<count {
            guard start + offset < scalars.count,
                let digit = hexValue(scalars[start + offset])
            else { return nil }
            value = value << 4 | digit
        }
        return value
    }

    private static func hexValue(_ scalar: Unicode.Scalar) -> UInt32? {
        switch scalar.value {
        case 0x30...0x39: return scalar.value - 0x30
        case 0x61...0x66: return scalar.value - 0x61 + 10
        case 0x41...0x46: return scalar.value - 0x41 + 10
        default: return nil
        }
    }

    /// Quotes and backslashes are dropped from the decoded text, as upstream does, so a
    /// quote cannot split a key or URL into something the denylist misses.
    private static func strippingQuoting(_ text: String) -> String {
        var out = String.UnicodeScalarView()
        out.reserveCapacity(text.unicodeScalars.count)
        for scalar in text.unicodeScalars where !isStripped(scalar) {
            out.append(scalar)
        }
        return String(out)
    }

    private static func isStripped(_ scalar: Unicode.Scalar) -> Bool {
        scalar == "\"" || scalar == "'" || scalar == "`" || scalar == "\\"
    }
}
