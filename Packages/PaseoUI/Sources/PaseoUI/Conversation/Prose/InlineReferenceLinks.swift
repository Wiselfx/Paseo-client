import Foundation
import PaseoStore

/// Forge shorthand (`#12`, `owner/repo#12`) and agent command links (`` `/code-review` ``) in
/// assistant Markdown (CH29). Upstream: `useForgeShorthand` (`app/src/git/forge-shorthand`) and
/// `useAgentCommandHints`/`matchCommandLink` (`app/src/agent-commands`).
///
/// Both are recognised while the AST becomes `MarkdownInline`: a reference replaces its text with
/// a `.link`, and an inline code span naming a known command becomes a `.link` whose child is the
/// `.code`, so the pill and the tap both survive. Nothing is re-parsed at render time.
struct InlineReferenceContext: Hashable, Sendable {
    /// The workspace forge id (`github`, `gitlab`, …); nil is treated as GitHub, as upstream does.
    var forge: String? = nil
    /// The workspace's origin remote (https, ssh or scp style).
    var remoteURL: String? = nil
    /// The agent's slash-command names, without the leading slash.
    var commandNames: Set<String> = []

    /// The app's forge links are GitHub cloud links; another forge's shorthand stays plain.
    var isGitHub: Bool { forge == nil || forge?.lowercased() == "github" }

    /// Whether a reference can resolve at all: a GitHub forge with a remote that parses to
    /// `owner/repo`. The path pre-pass only needs this (never the URL itself), so it stays a
    /// cheap value and the resolved URL is still computed by the parse.
    var enablesForgeReferences: Bool {
        isGitHub
            && remoteURL.map { GitHubURL.repositoryName(fromRemote: $0) != nil } == true
    }
}

enum InlineReferenceLinks {
    /// GitHub's one shorthand sigil: `#N`, optionally prefixed by `owner/repo`. GitHub has no
    /// `!` (its `#` targets `/issues/`, which GitHub redirects to a pull request).
    ///
    /// The bounds are upstream's: a reference never continues a word, path, URL fragment or
    /// entity (`#0`, `#08`, `foo#4`, `https://x/#7` and `#5abc` stay plain). The nested
    /// repository alternative is what makes `group/project#12` a reference, not a file path.
    private static let referenceRegex = try? NSRegularExpression(
        pattern:
            #"(?<![A-Za-z0-9_./@#!&-])((?:[A-Za-z0-9_.-]+(?:/[A-Za-z0-9_.-]+)+)?)#([1-9][0-9]{0,8})(?![A-Za-z0-9_])"#
    )

    /// Splits prose text into `.text` and `.link` pieces for `#12` / `owner/repo#12`, resolved
    /// against `context.remoteURL`. The caller only runs this on paragraph text outside code,
    /// fences and authored links (see `MarkdownInline.convertList`), and the match bounds keep
    /// references out of words, URLs and paths.
    static func textPieces(_ text: String, context: InlineReferenceContext) -> [MarkdownInline] {
        guard context.isGitHub, let remote = context.remoteURL, let referenceRegex else {
            return [.text(text)]
        }
        let ns = text as NSString
        let matches = referenceRegex.matches(
            in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return [.text(text)] }
        var pieces: [MarkdownInline] = []
        var cursor = 0
        for match in matches where match.range.location >= cursor {
            guard let url = resolvedURL(for: match, in: ns, remote: remote) else { continue }
            if match.range.location > cursor {
                pieces.append(
                    .text(
                        ns.substring(
                            with: NSRange(
                                location: cursor, length: match.range.location - cursor))))
            }
            pieces.append(
                .link(destination: url, children: [.text(ns.substring(with: match.range))]))
            cursor = match.range.location + match.range.length
        }
        if cursor < ns.length { pieces.append(.text(ns.substring(from: cursor))) }
        return pieces.isEmpty ? [.text(text)] : pieces
    }

    /// Whether a reference begins exactly at `location` and resolves. The file-path pre-pass
    /// asks this before it wraps a token: upstream puts the reference alternative ahead of path
    /// recognition, so `group/project.ts#12` is an issue reference, not a file path.
    static func matches(
        at location: Int, in text: String, context: InlineReferenceContext
    ) -> Bool {
        guard context.isGitHub, let remote = context.remoteURL, let referenceRegex,
            location >= 0
        else { return false }
        let ns = text as NSString
        guard location < ns.length else { return false }
        let range = NSRange(location: location, length: ns.length - location)
        guard
            let match = referenceRegex.firstMatch(in: text, options: .anchored, range: range),
            match.range.location == location
        else { return false }
        return resolvedURL(for: match, in: ns, remote: remote) != nil
    }

    /// The web URL of one regex match — `#12` or `owner/repo#12` — or nil when it does not
    /// resolve (unknown repository shape, non-positive number).
    private static func resolvedURL(
        for match: NSTextCheckingResult, in text: NSString, remote: String
    ) -> String? {
        let numberRange = match.range(at: 2)
        guard numberRange.location != NSNotFound,
            let number = Int(text.substring(with: numberRange))
        else { return nil }
        let repositoryRange = match.range(at: 1)
        let repository =
            repositoryRange.location == NSNotFound ? nil : text.substring(with: repositoryRange)
        return GitHubURL.referenceURL(
            remote: remote, repository: repository, number: number)
    }

    /// An inline code span naming a loaded command (`/code-review`) becomes a link that inserts
    /// the command into the composer; nil keeps it plain code. Exact match, as upstream's
    /// complete-code-span rule (text `/code-review/file` or an unknown name stays code).
    static func commandLink(_ code: String, context: InlineReferenceContext) -> MarkdownInline? {
        guard code.hasPrefix("/") else { return nil }
        let name = String(code.dropFirst())
        guard !name.isEmpty, context.commandNames.contains(name),
            let url = MarkdownAction.command(code).presentationURL
        else { return nil }
        return .link(destination: url.absoluteString, children: [.code(code)])
    }
}
