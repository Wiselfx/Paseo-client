import Foundation

/// A `###` section inside a changelog release.
struct ChangelogSection: Equatable, Sendable {
    /// The `###` heading text. Empty for a bare `###`.
    var title: String
    /// Verbatim Markdown under the heading.
    var body: String
}

/// One `##` release in CHANGELOG.md.
struct ChangelogRelease: Equatable, Sendable {
    /// Version as authored, stripped of link, bracket and `v` decoration.
    var version: String
    /// The heading tail after the version. Empty when the heading carried none.
    var date: String
    /// Verbatim Markdown before the first section. Empty when the release opens with one.
    var highlights: String
    /// The `###` sections in document order.
    var sections: [ChangelogSection]
}

/// Structural parser for a CHANGELOG.md document.
///
/// The document is authored in the repository, fetched at runtime, and rewritten on every release,
/// so this parser commits to exactly two facts: a `##` heading starts a release and a `###`
/// heading starts a section inside it. Whatever sits between the release heading and its first
/// section is the release's highlights; everything under a section is carried through verbatim
/// for the Markdown renderer, so callouts, quotes, code fences, tables and embeds need no change
/// here. Section titles are read, never matched, so renaming or adding one is a content change.
///
/// Fences are tracked because a fenced block whose contents look like a heading is the one way a
/// line scan can be fooled.
enum ChangelogParser {
    static func parse(_ markdown: String) -> [ChangelogRelease] {
        var drafts: [ReleaseDraft] = []
        var fence: FenceEdge?

        for line in lines(in: markdown) {
            if let edge = fenceEdge(in: line) {
                if let open = fence {
                    if edge.character == open.character, edge.count >= open.count { fence = nil }
                } else {
                    fence = edge
                }
            }

            if fence == nil {
                if let heading = headingText(in: line, hashes: 2) {
                    let split = splitReleaseHeading(heading)
                    drafts.append(ReleaseDraft(version: split.version, date: split.date))
                    continue
                }
                if !drafts.isEmpty, let heading = headingText(in: line, hashes: 3) {
                    drafts[drafts.count - 1].sections.append(
                        SectionDraft(title: removingATXClosing(heading)))
                    continue
                }
            }

            guard let release = drafts.indices.last else { continue }
            if let section = drafts[release].sections.indices.last {
                drafts[release].sections[section].lines.append(line)
            } else {
                drafts[release].highlights.append(line)
            }
        }

        return drafts.map(materialize)
    }

    /// ISO dates become the reader's locale; anything else the author wrote is shown as authored
    /// rather than guessed at.
    static func formatDate(_ date: String) -> String {
        guard isISODate(date) else { return date }
        let parts = date.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
            let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2])
        else { return date }

        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        let zone = TimeZone(secondsFromGMT: 0) ?? TimeZone(identifier: "UTC") ?? .current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        guard let value = calendar.date(from: components) else { return date }

        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.timeZone = zone
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter.string(from: value)
    }

    // MARK: - Drafts

    private struct FenceEdge {
        var character: Character
        var count: Int
    }

    private struct SectionDraft {
        var title: String
        var lines: [String] = []
    }

    private struct ReleaseDraft {
        var version: String
        var date: String
        var highlights: [String] = []
        var sections: [SectionDraft] = []
    }

    private static func materialize(_ draft: ReleaseDraft) -> ChangelogRelease {
        ChangelogRelease(
            version: draft.version,
            date: draft.date,
            highlights: trimBlankLines(draft.highlights),
            sections: draft.sections.map {
                ChangelogSection(title: $0.title, body: trimBlankLines($0.lines))
            })
    }

    private static func trimBlankLines(_ lines: [String]) -> String {
        var start = 0
        var end = lines.count
        while start < end, lines[start].trimmingCharacters(in: .whitespaces).isEmpty {
            start += 1
        }
        while end > start, lines[end - 1].trimmingCharacters(in: .whitespaces).isEmpty {
            end -= 1
        }
        return lines[start..<end].joined(separator: "\n")
    }

    // MARK: - Lines and headings

    private static func lines(in markdown: String) -> [String] {
        markdown.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            line.hasSuffix("\r") ? String(line.dropLast()) : String(line)
        }
    }

    /// `^\s*(`{3,}|~{3,})`, captured as the fence character and its run length.
    private static func fenceEdge(in line: String) -> FenceEdge? {
        var index = line.startIndex
        while index < line.endIndex, line[index].isWhitespace {
            index = line.index(after: index)
        }
        guard index < line.endIndex else { return nil }
        let character = line[index]
        guard character == "`" || character == "~" else { return nil }
        var count = 0
        while index < line.endIndex, line[index] == character {
            count += 1
            index = line.index(after: index)
        }
        return count >= 3 ? FenceEdge(character: character, count: count) : nil
    }

    /// `^ {0,3}##(?:[ \t]+(.*?))?[ \t]*$` for `hashes == 2`, and the `###` form for three. The
    /// whitespace after the hashes is what keeps `###` from matching the release pattern.
    private static func headingText(in line: String, hashes: Int) -> String? {
        var index = line.startIndex
        var leadingSpaces = 0
        while index < line.endIndex, line[index] == " ", leadingSpaces < 4 {
            leadingSpaces += 1
            index = line.index(after: index)
        }
        guard leadingSpaces <= 3 else { return nil }

        var seen = 0
        while index < line.endIndex, line[index] == "#", seen < hashes {
            seen += 1
            index = line.index(after: index)
        }
        guard seen == hashes else { return nil }
        if index == line.endIndex { return "" }
        guard line[index] == " " || line[index] == "\t" else { return nil }
        while index < line.endIndex, line[index] == " " || line[index] == "\t" {
            index = line.index(after: index)
        }
        return String(line[index...]).trimmingCharacters(in: .whitespaces)
    }

    /// Removes a closing ATX hash run (`[ \t]+#+$`), as in `## 1.2.3 - 2026-01-01 ##`.
    private static func removingATXClosing(_ text: String) -> String {
        var end = text.endIndex
        while end > text.startIndex {
            let previous = text.index(before: end)
            guard text[previous] == " " || text[previous] == "\t" else { break }
            end = previous
        }
        var hashStart = end
        while hashStart > text.startIndex {
            let previous = text.index(before: hashStart)
            guard text[previous] == "#" else { break }
            hashStart = previous
        }
        guard hashStart < end, hashStart > text.startIndex else { return String(text[..<end]) }
        let beforeHashes = text.index(before: hashStart)
        guard text[beforeHashes] == " " || text[beforeHashes] == "\t" else {
            return String(text[..<end])
        }
        return String(text[..<hashStart]).trimmingCharacters(in: .whitespaces)
    }

    // MARK: - Release heading

    private static func splitReleaseHeading(_ heading: String) -> (version: String, date: String) {
        let plain = replacingMarkdownLinks(in: removingATXClosing(heading))
            .trimmingCharacters(in: .whitespaces)

        if let separator = dashSeparator(in: plain) {
            let version = String(plain[..<separator.lowerBound])
                .trimmingCharacters(in: .whitespaces)
            let date = String(plain[separator.upperBound...])
                .trimmingCharacters(in: .whitespaces)
            return (normalizeVersion(version), date)
        }

        if plain.hasSuffix(")"), let open = plain.firstIndex(of: "(") {
            let inside = plain[plain.index(after: open)..<plain.index(before: plain.endIndex)]
            if !inside.isEmpty {
                let version = String(plain[..<open]).trimmingCharacters(in: .whitespaces)
                return (normalizeVersion(version), String(inside).trimmingCharacters(in: .whitespaces))
            }
        }

        return (normalizeVersion(plain), "")
    }

    /// `(.*?)\s+[-–—]\s+(.+)`: the earliest whitespace-wrapped dash, so a hyphen inside a version
    /// (as in `0.8.0-beta.1`) is not a separator.
    private static func dashSeparator(in text: String) -> Range<String.Index>? {
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "-" || character == "\u{2013}" || character == "\u{2014}" {
                let after = text.index(after: index)
                if index > text.startIndex, after < text.endIndex,
                    text[text.index(before: index)].isWhitespace, text[after].isWhitespace
                {
                    var start = index
                    while start > text.startIndex {
                        let previous = text.index(before: start)
                        guard text[previous].isWhitespace else { break }
                        start = previous
                    }
                    var end = after
                    while end < text.endIndex, text[end].isWhitespace {
                        end = text.index(after: end)
                    }
                    guard end < text.endIndex else { return nil }
                    return start..<end
                }
            }
            index = text.index(after: index)
        }
        return nil
    }

    /// `\[([^\]]*)\]\([^)]*\)` rewritten to its label, so a linked version keeps only the version.
    private static func replacingMarkdownLinks(in text: String) -> String {
        var result = ""
        var index = text.startIndex
        while index < text.endIndex {
            let character = text[index]
            if character == "[", let labelEnd = text[index...].firstIndex(of: "]") {
                let afterLabel = text.index(after: labelEnd)
                if afterLabel < text.endIndex, text[afterLabel] == "(",
                    let destinationEnd = text[afterLabel...].firstIndex(of: ")")
                {
                    result.append(contentsOf: text[text.index(after: index)..<labelEnd])
                    index = text.index(after: destinationEnd)
                    continue
                }
            }
            result.append(character)
            index = text.index(after: index)
        }
        return result
    }

    /// `^\[(.*)\]$` then `^v(?=\d)` with case-insensitive `v`.
    private static func normalizeVersion(_ raw: String) -> String {
        var value = raw.trimmingCharacters(in: .whitespaces)
        if value.count >= 2, value.hasPrefix("["), value.hasSuffix("]") {
            value = String(value.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        if value.count >= 2, value.first == "v" || value.first == "V" {
            let next = value[value.index(after: value.startIndex)]
            if next.isASCII, next.isNumber {
                value = String(value.dropFirst())
            }
        }
        return value
    }

    // MARK: - Dates

    /// `^\d{4}-\d{2}-\d{2}$`, ASCII digits only.
    private static func isISODate(_ value: String) -> Bool {
        let scalars = Array(value.unicodeScalars)
        guard scalars.count == 10 else { return false }
        guard scalars[4].value == 45, scalars[7].value == 45 else { return false }
        for index in [0, 1, 2, 3, 5, 6, 8, 9] {
            guard scalars[index].value >= 48, scalars[index].value <= 57 else { return false }
        }
        return true
    }
}
