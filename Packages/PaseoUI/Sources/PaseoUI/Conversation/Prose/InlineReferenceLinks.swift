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
            let numberRange = match.range(at: 2)
            guard numberRange.location != NSNotFound,
                let number = Int(ns.substring(with: numberRange))
            else { continue }
            let repositoryRange = match.range(at: 1)
            let repository =
                repositoryRange.location == NSNotFound ? nil : ns.substring(with: repositoryRange)
            guard
                let url = GitHubURL.referenceURL(
                    remote: remote, repository: repository, number: number)
            else { continue }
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
