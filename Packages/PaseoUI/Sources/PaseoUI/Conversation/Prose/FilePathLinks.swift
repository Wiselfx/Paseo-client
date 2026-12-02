#if canImport(UIKit)
import SwiftUI

/// M7g: file paths in chat text rendered as tappable links that open the workspace file viewer
/// (`paseo-file://file?path=…`).
///
/// Tokens are *candidates*, never resolved against the workspace at render time — the viewer's
/// own not-found state is the resolution. Matching: absolute/home-relative paths and relative
/// paths with at least one slash, ending in a `name.ext` filename (2–8 chars). The final
/// extension requirement is deliberate: bare words and bare directories never match. `.code`
/// spans are excluded by the callers.
enum FilePathLinks {
    static let scheme = "paseo-file"
    static let host = "file"
    static let queryName = "path"
    static let lineQueryName = "line"
    static let endQueryName = "end"

    /// A parsed `paseo-file:` target: the workspace path, plus the line or line range a link
    /// suffix named (RC22).
    struct Target: Equatable {
        let path: String
        let line: FileLineTarget?
    }

    /// Path candidate, optionally `@`-prefixed, any relative/absolute shape, with an optional
    /// line suffix: `#L12`, `#L12-L20`, `:12`, `:12:4`, `:12-20`, `(12,4)` or ` lines 12-20`
    /// (upstream `parseInlinePathToken` / `parseLineFragment`). The suffix is part of the match
    /// so the link's display text keeps it and the URL can carry the target.
    ///
    /// J2 §5: the extension must start with a letter — `[A-Za-z0-9]{1,8}` matched table
    /// numbers (`98.5`, `87.2`) as name `98` + extension `5`, so every score rendered blue
    /// and underlined. That also takes the version strings (`1.2.3`, `v2.0`).
    private static let pathPattern =
        #"(?<![\w/~@.-])(?:@)?(?:~?/|\.{1,2}/)?(?:[A-Za-z0-9_.-]+/)*[A-Za-z0-9_.-]+\.[A-Za-z][A-Za-z0-9]{0,7}(?:#[Ll][1-9][0-9]*(?:[Cc][0-9]+)?(?:-[Ll]?[1-9][0-9]*(?:[Cc][0-9]+)?)?|:[1-9][0-9]*(?::[0-9]+)?(?:-[1-9][0-9]*(?::[0-9]+)?)?|\([1-9][0-9]*(?:,[0-9]+)?(?:-[1-9][0-9]*(?:,[0-9]+)?)?\)|[ \t]+[Ll]ines?[ \t]+[1-9][0-9]*(?:-[1-9][0-9]*)?)?(?![\w/~-]|\.[A-Za-z0-9_])"#

    /// The raw text of the matched token (including a leading `@`).
    struct Match {
        let range: NSRange
        let path: String
        let line: FileLineTarget?
    }

    static func matches(in text: String) -> [Match] {
        guard let pathRegex else { return [] }
        let ns = text as NSString
        return pathRegex
            .matches(in: text, range: NSRange(location: 0, length: ns.length))
            .compactMap { result in
                // A tail segment after an unexpanded cmd.exe variable (`%TEMP%\debug.md`) is
                // not a file the opener can resolve, so it stays plain text (3abb0cb18e).
                guard !startsAfterVariable(text, at: result.range.location) else { return nil }
                let raw = ns.substring(with: result.range)
                let (path, line) = split(raw)
                return Match(range: result.range, path: path, line: line)
            }
    }

    /// A candidate whose whitespace-delimited token starts with `%VAR%\` or `%VAR%/` is not a
    /// link: the variable is a shell expression the file opener cannot expand. A literal `%`
    /// directory (`/abs/%TEMP%/notes.md`) does not start the token and still links.
    private static let variablePrefix = try? NSRegularExpression(pattern: #"%[^%\\/\s]+%[\\/]"#)

    private static func startsAfterVariable(_ text: String, at location: Int) -> Bool {
        guard location > 0, let variablePrefix else { return false }
        let ns = text as NSString
        // The token is everything from the previous whitespace to the match. One backward scan,
        // not a split of the whole prefix, because this runs per candidate in a long reply.
        let leading = ns.rangeOfCharacter(
            from: .whitespacesAndNewlines, options: .backwards,
            range: NSRange(location: 0, length: location))
        let start = leading.location == NSNotFound ? 0 : leading.location + leading.length
        guard start < location else { return false }
        // The scanner folds a leading `/` into the match itself (`%TEMP%/debug.md` matches
        // `/debug.md`), so include it when deciding what precedes the match.
        var end = location
        if end < ns.length, ns.character(at: end) == 0x2F { end += 1 }
        let tokenPrefix = ns.substring(with: NSRange(location: start, length: end - start))
        guard
            let match = variablePrefix.firstMatch(
                in: tokenPrefix, range: NSRange(location: 0, length: (tokenPrefix as NSString).length))
        else { return false }
        return match.range.location == 0
    }

    static func url(forPath path: String, line: FileLineTarget? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        var items = [URLQueryItem(name: queryName, value: path)]
        if let line {
            items.append(URLQueryItem(name: lineQueryName, value: String(line.start)))
            if let end = line.end {
                items.append(URLQueryItem(name: endQueryName, value: String(end)))
            }
        }
        components.queryItems = items
        return components.url
    }

    /// A `paseo-file:` URL as its path and line target, or nil when it is another URL.
    static func target(from url: URL) -> Target? {
        guard url.scheme == scheme, url.host == host,
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
            let path = items.first(where: { $0.name == queryName })?.value, !path.isEmpty
        else { return nil }
        let start = items.first(where: { $0.name == lineQueryName })?.value.flatMap { Int($0) }
        let end = items.first(where: { $0.name == endQueryName })?.value.flatMap { Int($0) }
        let line = start.flatMap { FileLineTarget(start: $0, end: end) }
        return Target(path: path, line: line)
    }

    static func path(from url: URL) -> String? {
        target(from: url)?.path
    }

    // MARK: Line suffix

    private static let hashSuffix = try? NSRegularExpression(
        pattern: #"^(.+)#[Ll]([1-9][0-9]*)(?:[Cc][0-9]+)?(?:-[Ll]?([1-9][0-9]*)(?:[Cc][0-9]+)?)?$"#)
    private static let colonSuffix = try? NSRegularExpression(
        pattern: #"^(.+?):([1-9][0-9]*)(?::[0-9]+)?(?:-([1-9][0-9]*)(?::[0-9]+)?)?$"#)
    private static let parenSuffix = try? NSRegularExpression(
        pattern: #"^(.+?)\(([1-9][0-9]*)(?:,[0-9]+)?(?:-([1-9][0-9]*)(?:,[0-9]+)?)?\)$"#)
    private static let wordSuffix = try? NSRegularExpression(
        pattern: #"^(.+?)[ \t]+lines?[ \t]+([1-9][0-9]*)(?:-([1-9][0-9]*))?$"#,
        options: .caseInsensitive)

    /// The path and optional line target in a token (a linkified match or an authored markdown
    /// destination), with any leading `@` stripped.
    static func split(_ token: String) -> (path: String, line: FileLineTarget?) {
        let body = token.hasPrefix("@") ? String(token.dropFirst()) : token
        for regex in [hashSuffix, colonSuffix, parenSuffix, wordSuffix] {
            if let result = suffixTarget(regex, in: body) { return result }
        }
        return (body, nil)
    }

    /// Group 1 is the path, group 2 the start line, group 3 the optional end line.
    private static func suffixTarget(
        _ regex: NSRegularExpression?, in token: String
    ) -> (path: String, line: FileLineTarget?)? {
        guard let regex else { return nil }
        let ns = token as NSString
        let full = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: token, range: full), match.numberOfRanges >= 4
        else { return nil }
        let path = ns.substring(with: match.range(at: 1))
        guard !path.isEmpty else { return nil }
        let start = Int(ns.substring(with: match.range(at: 2))) ?? 0
        let end = match.range(at: 3).location != NSNotFound
            ? Int(ns.substring(with: match.range(at: 3)))
            : nil
        return (path, FileLineTarget(start: start, end: end))
    }

    // MARK: Markdown pre-pass (assistant prose)

    private static let pathRegex: NSRegularExpression? = try? NSRegularExpression(pattern: pathPattern)
    /// Compiled once (P5-B): these were built per call, i.e. once per streamed token.
    private static let fenceRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"(?:^|\n)```[\s\S]*?(?:```|$)|(?:^|\n)~~~[\s\S]*?(?:~~~|$)"#)
    private static let inlineRegex: NSRegularExpression? = try? NSRegularExpression(pattern: #"`+[^`\n]*?`+"#)
    private static let authoredRegex: NSRegularExpression? = try? NSRegularExpression(pattern: #"\[[^\]]*\]\([^)]*\)"#)

    /// Replaces every path candidate outside protected spans (code fences, inline code, authored
    /// links) with a `paseo-file:` markdown link whose display text is the path itself — the same
    /// shape as upstream's `linkifyLocalPaths`. Path matches are conservative (a final path part
    /// with a dotted extension); `@` is stripped for the target.
    ///
    /// `references`: with forge shorthand enabled, a token that is part of a reference
    /// (`acme/util.ts#3`) is left alone — upstream puts the reference alternative ahead of path
    /// recognition, and the parse turns the whole token into an issue link. Without it the token
    /// stays a file link, as before.
    static func linkified(
        markdown: String, references: InlineReferenceContext? = nil
    ) -> String {
        guard let pathRegex else { return markdown }
        let linksReferences = references?.enablesForgeReferences == true
        let ns = markdown as NSString
        let full = NSRange(location: 0, length: ns.length)
        let protected = protectedRanges(of: markdown)

        var output = ""
        var cursor = 0
        for match in pathRegex.matches(in: markdown, range: full) {
            if match.range.location < cursor { continue }
            if startsAfterVariable(markdown, at: match.range.location) { continue }
            if protected.contains(where: { NSIntersectionRange($0, match.range).length != 0 }) {
                continue
            }
            if linksReferences, let references,
                InlineReferenceLinks.matches(
                    at: match.range.location, in: markdown, context: references)
            {
                continue
            }
            let token = ns.substring(with: match.range)
            let (path, line) = split(token)
            // A candidate ending in an authored-link destination would have matched inside it;
            // anything else here is safe to wrap.
            guard let url = url(forPath: path, line: line) else { continue }
            output += ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
            output += "[\(token)](\(url.absoluteString))"
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length { output += ns.substring(from: cursor) }
        return output
    }

    /// `linkified` memoized by source, for prose rendering (P3), now an LRU under a
    /// byte budget (P5-B): the previous table evicted wholesale at 64 entries, so a long
    /// answer lost its parse as it streamed.
    ///
    /// Linkifying is pure: four regex passes over the whole answer, ~0.7 ms per 8 k-char message,
    /// and SwiftUI asks for it on every body evaluation — not only when the text changed. Pieces
    /// are small and stable, so the LRU holds the recent ones at a bounded cost.
    static func linkifiedForProse(
        _ markdown: String, references: InlineReferenceContext? = nil
    ) -> String {
        let key = LinkifiedKey(
            source: markdown, enablesReferences: references?.enablesForgeReferences == true)
        if let cached = linkifiedCache.value(for: key) { return cached }
        let result = linkified(markdown: markdown, references: references)
        linkifiedCache.setValue(result, for: key)
        return result
    }

    /// What the pre-pass output depends on: the source, plus whether a forge reference may
    /// claim a token (only then does a path candidate yield).
    private struct LinkifiedKey: Hashable {
        let source: String
        let enablesReferences: Bool
    }

    /// Thread-safe cache, reached through `linkifiedForProse`.
    private static let linkifiedCache = ProseCache<LinkifiedKey, String>(
        budget: 4 * 1024 * 1024,
        countLimit: 512,
        cost: { key, linked in key.source.utf8.count + linked.utf8.count })

    /// Fenced code blocks, inline code spans and authored links — path candidates never linkify
    /// inside them.
    private static func protectedRanges(of text: String) -> [NSRange] {
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        var ranges: [NSRange] = []

        // Fenced code blocks (``` or ~~~), line-anchored.
        if let fenceRegex {
            ranges += fenceRegex.matches(in: text, range: full).map(\.range)
        }
        // Inline code spans (any backtick run, same length closed).
        if let inlineRegex {
            ranges += inlineRegex.matches(in: text, range: full).map(\.range)
        }
        // Authored links.
        if let authoredRegex {
            ranges += authoredRegex.matches(in: text, range: full).map(\.range)
        }
        return ranges
    }

    /// Your bubble's text with every file-path candidate as a `paseo-file:` link, or nil when it
    /// names none (the bubble then draws the plain string). Memoized by text: a bubble asks on
    /// every body pass, the regex runs once per message. The runs carry no colour or body font,
    /// so the bubble's own ink, size and tint apply; a link is the mono face, underlined.
    static func bubbleText(_ text: String) -> AttributedString? {
        // The mono link runs bake in the Code font family, so it is part of the memo key: a
        // family change must not serve the old face. Reading it also subscribes the bubble.
        let key = "\(AppearanceSettingsStore.currentCodeFontFamily())\u{1F}\(text)"
        if let cached = bubbleCache.value(for: key) { return cached.value }
        let result = bubbleLinks(text)
        bubbleCache.setValue(BubbleLinks(value: result), for: key)
        return result
    }

    private struct BubbleLinks {
        let value: AttributedString?
    }

    private static let bubbleCache = ProseCache<String, BubbleLinks>(
        budget: 2 * 1024 * 1024, countLimit: 512, cost: { text, _ in text.utf8.count * 3 })

    private static func bubbleLinks(_ text: String) -> AttributedString? {
        let found = matches(in: text)
        guard !found.isEmpty else { return nil }
        var result = AttributedString()
        let ns = text as NSString
        var cursor = 0
        for match in found {
            if match.range.location > cursor {
                result.append(AttributedString(
                    ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))))
            }
            var linked = AttributedString(ns.substring(with: match.range))
            linked.font = ClaudeTypography().mono(15)
            linked.underlineStyle = .single
            linked.link = url(forPath: match.path, line: match.line)
            result.append(linked)
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length { result.append(AttributedString(ns.substring(from: cursor))) }
        return result
    }
}
#endif
