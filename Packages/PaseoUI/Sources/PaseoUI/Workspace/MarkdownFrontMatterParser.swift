#if canImport(UIKit)
import Foundation

/// A line-oriented YAML reader for Markdown front matter, and the value model it builds.
///
/// This covers the subset real front matter uses: mappings, block and flow sequences, flow maps,
/// quoted and plain scalars, and `|`/`>` block scalars. It stops at the first construct it does not
/// understand and reports failure, so the caller can fall back to the untouched source.
struct MarkdownFrontMatterParser {
    struct Entry {
        let key: String
        let value: Value
    }

    /// One YAML value, reduced to what the table needs. Numbers and booleans keep their resolved
    /// meaning so a nested value serialises back the way `yaml.stringify` would write it.
    enum Value {
        case null
        case text(String)
        case number(String)
        case boolean(Bool)
        case sequence([Value])
        case mapping([Entry])

        /// Scalars become their text (`null` for null), a sequence of scalars becomes a
        /// comma-joined line, and anything deeper is written back as YAML. This mirrors
        /// upstream's `formatFrontMatterValue`.
        var display: String {
            switch self {
            case .null:
                return "null"
            case .text(let text), .number(let text):
                return text
            case .boolean(let flag):
                return flag ? "true" : "false"
            case .sequence(let items):
                if items.allSatisfy({ $0.isScalar }) {
                    return items.map { $0.display }.joined(separator: ", ")
                }
                return serialized
            case .mapping:
                return serialized
            }
        }

        private var isScalar: Bool {
            switch self {
            case .sequence, .mapping: return false
            case .null, .text, .number, .boolean: return true
            }
        }

        private var serialized: String {
            Self.serialize(self, indent: 0).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        private static func serialize(_ value: Value, indent: Int) -> String {
            let pad = String(repeating: " ", count: indent)
            switch value {
            case .null:
                return "null"
            case .text(let text):
                return quoted(text)
            case .number(let number):
                return number
            case .boolean(let flag):
                return flag ? "true" : "false"
            case .mapping(let entries):
                guard !entries.isEmpty else { return "{}" }
                return entries.map { entry in
                    let key = quoted(entry.key)
                    switch entry.value {
                    case .mapping(let nested) where !nested.isEmpty:
                        return "\(pad)\(key):\n\(serialize(.mapping(nested), indent: indent + 2))"
                    case .sequence(let items) where !items.isEmpty:
                        return "\(pad)\(key):\n\(serialize(.sequence(items), indent: indent + 2))"
                    default:
                        return "\(pad)\(key): \(serialize(entry.value, indent: indent))"
                    }
                }.joined(separator: "\n")
            case .sequence(let items):
                guard !items.isEmpty else { return "[]" }
                let itemPad = String(repeating: " ", count: indent + 2)
                return items.map { item in
                    switch item {
                    case .mapping(let nested) where !nested.isEmpty:
                        let body = serialize(.mapping(nested), indent: indent + 2)
                        let rest = String(body.dropFirst(prefixLength(body, matching: itemPad)))
                        return pad + "- " + rest
                    case .sequence(let nested) where !nested.isEmpty:
                        let body = serialize(.sequence(nested), indent: indent + 2)
                        let rest = String(body.dropFirst(prefixLength(body, matching: itemPad)))
                        return pad + "- " + rest
                    default:
                        return "\(pad)- \(serialize(item, indent: indent + 2))"
                    }
                }.joined(separator: "\n")
            }
        }

        private static func prefixLength(_ text: String, matching prefix: String) -> Int {
            text.hasPrefix(prefix) ? prefix.count : 0
        }

        /// A scalar string safe to write into YAML. `yaml.stringify` quotes anything that would
        /// read back as a different type or that contains a structural character.
        private static func quoted(_ text: String) -> String {
            guard needsQuotes(text) else { return text }
            if text.contains("\n") || text.contains("\r") {
                var escaped = ""
                for character in text {
                    switch character {
                    case "\\": escaped += "\\\\"
                    case "\"": escaped += "\\\""
                    case "\n": escaped += "\\n"
                    case "\r": escaped += "\\r"
                    case "\t": escaped += "\\t"
                    default: escaped.append(character)
                    }
                }
                return "\"\(escaped)\""
            }
            return "'" + text.replacingOccurrences(of: "'", with: "''") + "'"
        }

        private static func needsQuotes(_ text: String) -> Bool {
            guard !text.isEmpty else { return true }
            guard text == text.trimmingCharacters(in: .whitespaces) else { return true }
            switch text {
            case "null", "Null", "NULL", "~", "true", "True", "TRUE", "false", "False", "FALSE":
                return true
            default:
                break
            }
            if MarkdownFrontMatterParser.parsedNumber(text) != nil { return true }
            if let first = text.first, "-?:,[]{}#&*!|>'\"%@`".contains(first) { return true }
            if text.range(of: ": ") != nil || text.range(of: " #") != nil { return true }
            return text.contains("\n") || text.contains("\r")
        }
    }

    private struct Line {
        let raw: String
        let indent: Int
        let content: String
        let startsWithTab: Bool

        init(raw: String) {
            self.raw = raw
            var spaces = 0
            var index = raw.startIndex
            while index < raw.endIndex, raw[index] == " " {
                spaces += 1
                index = raw.index(after: index)
            }
            indent = spaces
            content = String(raw[index...])
            startsWithTab = content.first == "\t"
        }

        var isBlank: Bool { content.allSatisfy { $0 == " " || $0 == "\t" } }
        var isComment: Bool { content.hasPrefix("#") }
    }

    private enum BlockStyle {
        case literal
        case folded
    }

    private enum Chomping {
        case clip
        case strip
        case keep
    }

    private struct BlockScalarHeader {
        let style: BlockStyle
        let chomping: Chomping
        let indent: Int?
    }

    private var lines: [Line]
    private var index = 0
    private var failed = false

    private init(_ source: String) {
        lines = source.split(separator: "\n", omittingEmptySubsequences: false).map {
            var raw = String($0)
            if raw.hasSuffix("\r") { raw.removeLast() }
            return Line(raw: raw)
        }
    }

    // MARK: Entry point

    /// The header's entries and the body after it, or nil when the document is anything but a
    /// valid mapping (which leaves the caller to show the source whole).
    static func parse(_ source: String) -> (entries: [Entry], body: String)? {
        guard let (yaml, body) = frontMatterSplit(source) else { return nil }
        var parser = Self(yaml)
        guard let entries = parser.parseTopLevelMapping() else { return nil }
        return (entries, body)
    }

    /// The upstream pattern `/^﻿?---[ \t]*\r?\n([\s\S]*?)\r?\n---[ \t]*(?:\r?\n|$)/`,
    /// without the regex: the opening line is exactly `---`, the header ends at the first
    /// following line that is exactly `---`, and the body starts after that line's line break.
    private static func frontMatterSplit(_ source: String) -> (yaml: String, body: String)? {
        var rest = source[...]
        if rest.first == "\u{FEFF}" { rest = rest.dropFirst() }
        guard let firstNewline = rest.firstIndex(of: "\n") else { return nil }
        var opening = rest[..<firstNewline]
        if opening.last == "\r" { opening = opening.dropLast() }
        guard opening.hasPrefix("---") else { return nil }
        guard opening.dropFirst(3).allSatisfy({ $0 == " " || $0 == "\t" }) else { return nil }

        let contentStart = rest.index(after: firstNewline)
        var cursor = contentStart
        while cursor < rest.endIndex {
            let lineEnd = rest[cursor...].firstIndex(of: "\n") ?? rest.endIndex
            var line = rest[cursor..<lineEnd]
            if line.last == "\r" { line = line.dropLast() }
            if line.hasPrefix("---"),
                line.dropFirst(3).allSatisfy({ $0 == " " || $0 == "\t" })
            {
                var yamlEnd = cursor
                if yamlEnd > contentStart {
                    // Drop the line break that ended the header's last content line.
                    yamlEnd = rest.index(before: yamlEnd)
                    if yamlEnd > contentStart, rest[rest.index(before: yamlEnd)] == "\r" {
                        yamlEnd = rest.index(before: yamlEnd)
                    }
                }
                let bodyStart = lineEnd < rest.endIndex ? rest.index(after: lineEnd) : rest.endIndex
                return (String(rest[contentStart..<yamlEnd]), String(rest[bodyStart...]))
            }
            guard lineEnd < rest.endIndex else { return nil }
            cursor = rest.index(after: lineEnd)
        }
        return nil
    }

    private mutating func parseTopLevelMapping() -> [Entry]? {
        guard let value = parseBlock(indent: 0), !failed, atEnd() else { return nil }
        guard case .mapping(let entries) = value else { return nil }
        return entries
    }

    // MARK: Blocks

    private mutating func parseBlock(indent: Int) -> Value? {
        skipTrivia()
        guard !failed, index < lines.count, lines[index].indent == indent else { return nil }
        let line = lines[index]
        if Self.isSequenceEntry(line.content) {
            return parseSequence(indent: indent)
        }
        // A flow collection can be a block node on its own line: a root flow mapping
        // (`{a: 1}`), or a mapping's value written as `key:` then `{a: 1}`.
        if line.content.hasPrefix("{") || line.content.hasPrefix("[") {
            index += 1
            return parseValue(line.content, parentIndent: indent)
        }
        return parseMapping(indent: indent)
    }

    private mutating func parseMapping(indent: Int) -> Value? {
        var entries: [Entry] = []
        var seen = Set<String>()
        while true {
            skipTrivia()
            guard !failed else { return nil }
            guard index < lines.count else { break }
            let line = lines[index]
            if line.indent < indent { break }
            guard line.indent == indent else { return nil }
            guard !Self.isSequenceEntry(line.content),
                let (key, rest) = Self.splitKey(line.content)
            else { return nil }
            // `yaml.parseDocument` treats a duplicate key at any depth as an error, and
            // upstream then shows the source whole. Ours must reject it too, not render a
            // table that silently drops or keeps one of the values.
            guard seen.insert(key).inserted else { return nil }
            index += 1
            guard let value = parseValue(rest, parentIndent: indent) else { return nil }
            entries.append(Entry(key: key, value: value))
        }
        return .mapping(entries)
    }

    private mutating func parseSequence(indent: Int) -> Value? {
        var items: [Value] = []
        while true {
            skipTrivia()
            guard !failed else { return nil }
            guard index < lines.count else { break }
            let line = lines[index]
            if line.indent < indent { break }
            guard line.indent == indent else { return nil }
            guard Self.isSequenceEntry(line.content) else { break }
            guard let remainder = Self.sequenceRemainder(line.content) else { return nil }
            index += 1

            if remainder.trimmingCharacters(in: .whitespaces).isEmpty {
                guard let value = parseNestedBlock(parentIndent: indent) else { return nil }
                items.append(value)
            } else if Self.splitKey(remainder) != nil {
                // `- key: value` is a mapping item that starts on the dash's line. Put it back
                // as a line at the item's indentation so the mapping reader handles the rest.
                let virtualIndent = indent + 2
                lines.insert(
                    Line(raw: String(repeating: " ", count: virtualIndent) + remainder),
                    at: index)
                guard let value = parseBlock(indent: virtualIndent) else { return nil }
                items.append(value)
            } else {
                guard let value = parseValue(remainder, parentIndent: indent) else { return nil }
                items.append(value)
            }
        }
        return .sequence(items)
    }

    // MARK: Values

    private mutating func parseValue(_ text: String, parentIndent: Int) -> Value? {
        var trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("#") {
            trimmed = ""
        } else {
            trimmed = Self.strippingComment(trimmed)
                .trimmingCharacters(in: .whitespaces)
        }
        if trimmed.isEmpty { return parseNestedBlock(parentIndent: parentIndent) }
        if trimmed.first == "|" || trimmed.first == ">" {
            guard let header = Self.blockScalarHeader(trimmed) else { return nil }
            return parseBlockScalar(header, parentIndent: parentIndent)
        }
        if trimmed.first == "&" || trimmed.first == "*" || trimmed.first == "!" { return nil }
        if trimmed.first == "[" { return Self.flowSequence(trimmed) }
        if trimmed.first == "{" { return Self.flowMapping(trimmed) }
        return Self.scalar(trimmed)
    }

    private mutating func parseNestedBlock(parentIndent: Int) -> Value? {
        skipTrivia()
        guard !failed else { return nil }
        guard index < lines.count else { return .null }
        let next = lines[index]
        if next.indent > parentIndent { return parseBlock(indent: next.indent) }
        // A block sequence may sit at the same indentation as the key it belongs to.
        if next.indent == parentIndent, Self.isSequenceEntry(next.content) {
            return parseSequence(indent: parentIndent)
        }
        return .null
    }

    private mutating func parseBlockScalar(
        _ header: BlockScalarHeader, parentIndent: Int
    ) -> Value? {
        var content: [String] = []
        var contentIndent = header.indent.map { parentIndent + $0 }
        while index < lines.count {
            let line = lines[index]
            if line.isBlank {
                content.append("")
                index += 1
                continue
            }
            guard line.indent > parentIndent else { break }
            if contentIndent == nil { contentIndent = line.indent }
            guard let indent = contentIndent, line.indent >= indent else { break }
            content.append(String(line.raw.dropFirst(indent)))
            index += 1
        }

        var body: String
        switch header.style {
        case .literal: body = content.joined(separator: "\n")
        case .folded: body = Self.folded(content)
        }
        switch header.chomping {
        case .strip:
            while body.hasSuffix("\n") { body.removeLast() }
        case .clip:
            while body.hasSuffix("\n") { body.removeLast() }
            if !body.isEmpty { body.append("\n") }
        case .keep:
            if !body.isEmpty { body.append("\n") }
        }
        return .text(body)
    }

    // MARK: Cursor

    private mutating func skipTrivia() {
        while index < lines.count {
            let line = lines[index]
            if line.isBlank {
                index += 1
                continue
            }
            if line.startsWithTab {
                failed = true
                return
            }
            if line.isComment {
                index += 1
                continue
            }
            return
        }
    }

    private mutating func atEnd() -> Bool {
        skipTrivia()
        return !failed && index >= lines.count
    }

    // MARK: Lines

    private static func isSequenceEntry(_ content: String) -> Bool {
        guard content.hasPrefix("-") else { return false }
        if content.count == 1 { return true }
        let second = content[content.index(after: content.startIndex)]
        return second == " " || second == "\t"
    }

    private static func sequenceRemainder(_ content: String) -> String? {
        guard content.hasPrefix("-") else { return nil }
        let rest = content.dropFirst()
        if rest.isEmpty { return "" }
        guard rest.first == " " || rest.first == "\t" else { return nil }
        return String(rest.drop(while: { $0 == " " || $0 == "\t" }))
    }

    /// Splits `key: rest` at the first colon followed by whitespace or the line's end, ignoring
    /// colons inside quotes.
    private static func splitKey(_ content: String) -> (key: String, rest: String)? {
        // `{` and `[` start a flow collection, never a block mapping key. Without this,
        // `{a: 1, b: 2}` would be read as the bogus key `{a` with value `1, b: 2}`.
        guard content.first != "{", content.first != "[" else { return nil }
        var single = false
        var double = false
        var escaped = false
        var cursor = content.startIndex
        while cursor < content.endIndex {
            let character = content[cursor]
            if escaped {
                escaped = false
            } else if double && character == "\\" {
                escaped = true
            } else if character == "'" && !double {
                single.toggle()
            } else if character == "\"" && !single {
                double.toggle()
            } else if character == ":" && !single && !double {
                let next = content.index(after: cursor)
                if next == content.endIndex || content[next] == " " || content[next] == "\t" {
                    let rawKey = content[..<cursor].trimmingCharacters(in: .whitespaces)
                    guard let key = keyText(rawKey) else { return nil }
                    return (key, String(content[next...]))
                }
            }
            cursor = content.index(after: cursor)
        }
        return nil
    }

    private static func keyText(_ raw: String) -> String? {
        guard !raw.isEmpty else { return nil }
        if raw.first == "\"" { return doubleQuoted(raw) }
        if raw.first == "'" { return singleQuoted(raw) }
        return raw
    }

    // MARK: Scalars

    private static func scalar(_ text: String) -> Value? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return .null }
        if trimmed.first == "\"" { return doubleQuoted(trimmed).map(Value.text) }
        if trimmed.first == "'" { return singleQuoted(trimmed).map(Value.text) }
        switch trimmed {
        case "null", "Null", "NULL", "~": return .null
        case "true", "True", "TRUE": return .boolean(true)
        case "false", "False", "FALSE": return .boolean(false)
        default: break
        }
        if let number = parsedNumber(trimmed) { return .number(number) }
        return .text(trimmed)
    }

    private static func strippingComment(_ text: String) -> String {
        var single = false
        var double = false
        var escaped = false
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let character = text[cursor]
            if escaped {
                escaped = false
            } else if double && character == "\\" {
                escaped = true
            } else if character == "'" && !double {
                single.toggle()
            } else if character == "\"" && !single {
                double.toggle()
            } else if character == "#" && !single && !double {
                let previous = cursor == text.startIndex ? nil : text[text.index(before: cursor)]
                if previous == nil || previous == " " || previous == "\t" {
                    return String(text[..<cursor])
                }
            }
            cursor = text.index(after: cursor)
        }
        return text
    }

    private static func singleQuoted(_ text: String) -> String? {
        guard text.first == "'" else { return nil }
        var result = ""
        var cursor = text.index(after: text.startIndex)
        while cursor < text.endIndex {
            let character = text[cursor]
            if character == "'" {
                let next = text.index(after: cursor)
                if next < text.endIndex {
                    guard text[next] == "'" else { return nil }
                    result.append("'")
                    cursor = text.index(after: next)
                    continue
                }
                return result
            }
            result.append(character)
            cursor = text.index(after: cursor)
        }
        return nil
    }

    private static func doubleQuoted(_ text: String) -> String? {
        guard text.first == "\"", text.count >= 2 else { return nil }
        let closing = text.index(before: text.endIndex)
        var result = ""
        var cursor = text.index(after: text.startIndex)
        while cursor < text.endIndex {
            let character = text[cursor]
            if character == "\"" {
                return cursor == closing ? result : nil
            }
            guard character == "\\" else {
                result.append(character)
                cursor = text.index(after: cursor)
                continue
            }
            let escaped = text.index(after: cursor)
            guard escaped < text.endIndex else { return nil }
            let code = text[escaped]
            switch code {
            case "0": result.append("\0")
            case "a": result.append("\u{07}")
            case "b": result.append("\u{08}")
            case "t": result.append("\t")
            case "n": result.append("\n")
            case "v": result.append("\u{0B}")
            case "f": result.append("\u{0C}")
            case "r": result.append("\r")
            case "e": result.append("\u{1B}")
            case " ": result.append(" ")
            case "\"": result.append("\"")
            case "/": result.append("/")
            case "\\": result.append("\\")
            case "N": result.append("\u{85}")
            case "_": result.append("\u{A0}")
            case "L": result.append("\u{2028}")
            case "P": result.append("\u{2029}")
            case "x", "u", "U":
                let length = code == "x" ? 2 : (code == "u" ? 4 : 8)
                let digitsStart = text.index(after: escaped)
                guard let digitsEnd = text.index(
                    digitsStart, offsetBy: length, limitedBy: text.endIndex)
                else { return nil }
                let digits = text[digitsStart..<digitsEnd]
                guard let value = UInt32(digits, radix: 16), let scalar = UnicodeScalar(value)
                else { return nil }
                result.unicodeScalars.append(scalar)
                cursor = digitsEnd
                continue
            default:
                return nil
            }
            cursor = text.index(after: escaped)
        }
        return nil
    }

    /// A JS `String(number)` for the YAML core schema's numbers, so `1.0` shows as `1` and quoted
    /// text that merely looks numeric stays text.
    static func parsedNumber(_ text: String) -> String? {
        var body = text
        var negative = false
        if body.hasPrefix("-") {
            negative = true
            body.removeFirst()
        } else if body.hasPrefix("+") {
            body.removeFirst()
        }
        let lower = body.lowercased()
        func signed(_ value: Int64) -> String { String(negative ? -value : value) }

        if lower.hasPrefix("0x"), let value = Int64(lower.dropFirst(2), radix: 16) {
            return signed(value)
        }
        if lower.hasPrefix("0o"), let value = Int64(lower.dropFirst(2), radix: 8) {
            return signed(value)
        }
        if lower.hasPrefix("0b"), let value = Int64(lower.dropFirst(2), radix: 2) {
            return signed(value)
        }
        if !lower.isEmpty, lower.allSatisfy({ $0.isASCII && $0.isNumber }),
            let value = Int64(lower)
        {
            return signed(value)
        }
        if lower == ".inf" { return negative ? "-Infinity" : "Infinity" }
        if lower == ".nan" { return "NaN" }
        guard lower.contains(".") || lower.contains("e") else { return nil }
        guard lower.allSatisfy({ $0.isNumber || $0 == "." || $0 == "e" || $0 == "-" || $0 == "+" }),
            let value = Double(lower)
        else { return nil }
        return formatDouble(negative ? -value : value)
    }

    private static func formatDouble(_ value: Double) -> String {
        if value.isNaN { return "NaN" }
        if value.isInfinite { return value < 0 ? "-Infinity" : "Infinity" }
        if value == value.rounded(), abs(value) < 9.2e18 {
            return String(Int64(value))
        }
        var text = String(value)
        guard let marker = text.firstIndex(where: { $0 == "e" || $0 == "E" }) else { return text }
        var exponent = String(text[text.index(after: marker)...])
        let mantissa = String(text[..<marker])
        var negativeExponent = false
        if exponent.hasPrefix("-") {
            negativeExponent = true
            exponent.removeFirst()
        } else if exponent.hasPrefix("+") {
            exponent.removeFirst()
        }
        while exponent.count > 1, exponent.hasPrefix("0") { exponent.removeFirst() }
        return mantissa + "e" + (negativeExponent ? "-" : "+") + exponent
    }

    private static func blockScalarHeader(_ text: String) -> BlockScalarHeader? {
        guard let first = text.first, first == "|" || first == ">" else { return nil }
        var chomping = Chomping.clip
        var indent: Int?
        for character in text.dropFirst() {
            switch character {
            case "-":
                guard chomping == .clip else { return nil }
                chomping = .strip
            case "+":
                guard chomping == .clip else { return nil }
                chomping = .keep
            case "1"..."9":
                guard indent == nil else { return nil }
                indent = character.wholeNumberValue
            default:
                return nil
            }
        }
        return BlockScalarHeader(
            style: first == "|" ? .literal : .folded, chomping: chomping, indent: indent)
    }

    private static func folded(_ lines: [String]) -> String {
        var result = ""
        var pendingBreaks = 0
        var wroteLine = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                pendingBreaks += 1
                continue
            }
            if wroteLine {
                result += pendingBreaks == 0 ? " " : String(repeating: "\n", count: pendingBreaks)
            }
            result += trimmed
            wroteLine = true
            pendingBreaks = 0
        }
        return result
    }

    // MARK: Flow collections

    private static func flowSequence(_ text: String) -> Value? {
        guard text.first == "[", text.last == "]" else { return nil }
        let body = String(text.dropFirst().dropLast())
        let trimmedBody = body.trimmingCharacters(in: .whitespaces)
        if trimmedBody.isEmpty { return .sequence([]) }
        guard var parts = splitFlow(body) else { return nil }
        if let last = parts.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            guard trimmedBody.hasSuffix(",") else { return nil }
            parts.removeLast()
        }
        var items: [Value] = []
        for part in parts {
            guard !part.trimmingCharacters(in: .whitespaces).isEmpty,
                let item = flowItem(part)
            else { return nil }
            items.append(item)
        }
        return .sequence(items)
    }

    private static func flowMapping(_ text: String) -> Value? {
        guard text.first == "{", text.last == "}" else { return nil }
        let body = String(text.dropFirst().dropLast())
        let trimmedBody = body.trimmingCharacters(in: .whitespaces)
        if trimmedBody.isEmpty { return .mapping([]) }
        guard var parts = splitFlow(body) else { return nil }
        if let last = parts.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            guard trimmedBody.hasSuffix(",") else { return nil }
            parts.removeLast()
        }
        var entries: [Entry] = []
        var seen = Set<String>()
        for part in parts {
            guard let (key, rawValue) = splitFlowEntry(part) else { return nil }
            guard seen.insert(key).inserted else { return nil }
            let trimmedValue = rawValue.trimmingCharacters(in: .whitespaces)
            let value: Value
            if trimmedValue.isEmpty {
                value = .null
            } else {
                guard let parsed = flowItem(trimmedValue) else { return nil }
                value = parsed
            }
            entries.append(Entry(key: key, value: value))
        }
        return .mapping(entries)
    }

    private static func flowItem(_ text: String) -> Value? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.first == "[" { return flowSequence(trimmed) }
        if trimmed.first == "{" { return flowMapping(trimmed) }
        return scalar(trimmed)
    }

    private static func splitFlow(_ text: String) -> [String]? {
        var parts: [String] = []
        var current = ""
        var depth = 0
        var single = false
        var double = false
        var escaped = false
        for character in text {
            if escaped {
                current.append(character)
                escaped = false
                continue
            }
            if double && character == "\\" {
                current.append(character)
                escaped = true
                continue
            }
            if character == "'" && !double {
                single.toggle()
                current.append(character)
                continue
            }
            if character == "\"" && !single {
                double.toggle()
                current.append(character)
                continue
            }
            if !single && !double {
                if character == "[" || character == "{" { depth += 1 }
                if character == "]" || character == "}" {
                    depth -= 1
                    if depth < 0 { return nil }
                }
                if character == "," && depth == 0 {
                    parts.append(current)
                    current = ""
                    continue
                }
            }
            current.append(character)
        }
        guard !single, !double, !escaped, depth == 0 else { return nil }
        parts.append(current)
        return parts
    }

    /// A flow mapping entry's first top-level colon; in flow syntax it need not be followed by
    /// whitespace (`{a: 1}` and `{"a":1}` are both valid).
    private static func splitFlowEntry(_ text: String) -> (key: String, rest: String)? {
        var depth = 0
        var single = false
        var double = false
        var escaped = false
        var cursor = text.startIndex
        while cursor < text.endIndex {
            let character = text[cursor]
            if escaped {
                escaped = false
            } else if double && character == "\\" {
                escaped = true
            } else if character == "'" && !double {
                single.toggle()
            } else if character == "\"" && !single {
                double.toggle()
            } else if !single && !double {
                if character == "[" || character == "{" { depth += 1 }
                if character == "]" || character == "}" { depth -= 1 }
                if character == ":" && depth == 0 {
                    let rawKey = text[..<cursor].trimmingCharacters(in: .whitespaces)
                    guard let key = keyText(rawKey) else { return nil }
                    return (key, String(text[text.index(after: cursor)...]))
                }
            }
            cursor = text.index(after: cursor)
        }
        return nil
    }
}
#endif
