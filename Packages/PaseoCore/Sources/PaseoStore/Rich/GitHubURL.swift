import Foundation

// MARK: - GitHubURL (G9 C7)

// NOTE: RemoteImagePipeline/G9: the link kind coding agents print most. A pure parser
// over the `.linkCard` URL: same-repo PRs that match the checkout become the live PR
// card (C13); same-repo siblings resolve through forge search; everything else falls
// back to the metadata link card.

/// A parsed `github.com` URL. Only the shapes coding agents actually emit.
public struct GitHubURL: Sendable, Equatable, Hashable {
    public var owner: String
    public var repo: String
    public var kind: Kind

    public enum Kind: Sendable, Equatable, Hashable {
        /// The repo root (possibly with a tree/blob suffix, which the card ignores).
        case repo
        case pull(number: Int)
        case issue(number: Int)
        case commit(sha: String)
        case actionsRun(id: String)
    }

    /// Parses `https://github.com/<owner>/<repo>(/pull/<n>|/issues/<n>|/commit/<sha>|
    /// /actions/runs/<id>|…)`. Query strings and fragments are ignored; anything without
    /// an owner and repo (or a non-GitHub host) yields nil and renders as a plain link.
    public static func parse(_ urlString: String) -> GitHubURL? {
        guard let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
            let host = url.host?.lowercased(),
            host == "github.com" || host == "www.github.com"
        else { return nil }
        // pathComponents keeps "/" entries; drop them.
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 2 else { return nil }
        let owner = parts[0]
        var repo = parts[1]
        if repo.hasSuffix(".git") { repo = String(repo.dropLast(4)) }
        guard !owner.isEmpty, !repo.isEmpty else { return nil }
        let rest = Array(parts.dropFirst(2))
        if rest.isEmpty { return GitHubURL(owner: owner, repo: repo, kind: .repo) }
        switch rest[0].lowercased() {
        case "pull", "pulls":
            if rest.count >= 2, let number = Int(rest[1]) {
                return GitHubURL(owner: owner, repo: repo, kind: .pull(number: number))
            }
            return GitHubURL(owner: owner, repo: repo, kind: .repo)
        case "issues":
            if rest.count >= 2, let number = Int(rest[1]) {
                return GitHubURL(owner: owner, repo: repo, kind: .issue(number: number))
            }
            return GitHubURL(owner: owner, repo: repo, kind: .repo)
        case "commit":
            if rest.count >= 2, !rest[1].isEmpty {
                return GitHubURL(owner: owner, repo: repo, kind: .commit(sha: rest[1]))
            }
            return GitHubURL(owner: owner, repo: repo, kind: .repo)
        case "actions":
            if rest.count >= 3, rest[1].lowercased() == "runs", !rest[2].isEmpty {
                return GitHubURL(owner: owner, repo: repo, kind: .actionsRun(id: rest[2]))
            }
            return GitHubURL(owner: owner, repo: repo, kind: .repo)
        default:
            // tree/blob/releases/…: the repo card; the raw path adds no card value.
            return GitHubURL(owner: owner, repo: repo, kind: .repo)
        }
    }

    /// `owner/repo`, for same-repo matching against the checkout.
    public var slug: String { "\(owner)/\(repo)" }

    // MARK: - Forge shorthand (CH29)

    /// `owner/repo` of a GitHub origin remote — https, ssh or scp style — or nil for any
    /// other host. Shorthand references resolve against the remote the workspace carries,
    /// so a self-hosted or non-GitHub remote yields no link (the app's forge links are
    /// GitHub cloud links today, exactly as `parse` is).
    public static func repositoryName(fromRemote remote: String) -> String? {
        let trimmed = remote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var rest = trimmed
        let hasScheme = rest.range(of: "://") != nil
        if let scheme = rest.range(of: "://") {
            rest = String(rest[scheme.upperBound...])
        }
        // `git@host:owner/repo.git` and `ssh://git@host/owner/repo.git` carry a user.
        if let at = rest.firstIndex(of: "@") {
            rest = String(rest[rest.index(after: at)...])
        }
        // Split the authority (`host[:port]`) from the path. A scheme always ends its
        // authority at the first `/`; `ssh://git@host:22/owner/repo` otherwise read `22/owner`
        // as the repository. An scp-style remote splits at `:`, and a bare `host/path` at `/`.
        let separator: String.Index
        if hasScheme {
            guard let slash = rest.firstIndex(of: "/") else { return nil }
            separator = slash
        } else if let colon = rest.firstIndex(of: ":") {
            separator = colon
        } else if let slash = rest.firstIndex(of: "/") {
            separator = slash
        } else {
            return nil
        }
        var host = rest[..<separator].lowercased()
        // A scheme present may still carry `:port` in the authority.
        if let colon = host.firstIndex(of: ":") { host = String(host[..<colon]) }
        guard host == "github.com" || host == "www.github.com" else { return nil }
        var path = String(rest[rest.index(after: separator)...])
        while path.hasPrefix("/") { path = String(path.dropFirst()) }
        while path.hasSuffix("/") { path = String(path.dropLast()) }
        if path.hasSuffix(".git") { path = String(path.dropLast(4)) }
        let parts = path.split(separator: "/").filter { !$0.isEmpty }
        guard parts.count >= 2, parts.allSatisfy({ $0 != ".." }) else { return nil }
        return "\(parts[0])/\(parts[1])"
    }

    /// The web URL for a shorthand reference `#<number>` or `<owner>/<repo>#<number>`,
    /// resolved against a GitHub origin remote. GitHub's `#` targets `/issues/`; GitHub
    /// redirects an issue number that is actually a pull request. Nil for a non-GitHub
    /// remote, a non-positive number, or an unsafe repository path.
    public static func referenceURL(
        remote: String, repository: String? = nil, number: Int
    ) -> String? {
        // The shorthand grammar's `[1-9][0-9]{0,8}`: positive, at most nine digits.
        guard (1...999_999_999).contains(number),
            let remoteRepository = repositoryName(fromRemote: remote)
        else { return nil }
        let target: String
        if let repository, !repository.isEmpty {
            guard isValidRepository(repository) else { return nil }
            target = repository
        } else {
            target = remoteRepository
        }
        // The remote-derived repository can be malformed (`git@github.com:../x.git`); never
        // build a URL from it.
        guard isValidRepository(target) else { return nil }
        return "https://github.com/\(target)/issues/\(number)"
    }

    /// `owner/repo` (or a nested group path) without empty or `..` segments.
    private static func isValidRepository(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count >= 2 else { return false }
        return parts.allSatisfy { !$0.isEmpty && $0 != ".." }
    }
}
