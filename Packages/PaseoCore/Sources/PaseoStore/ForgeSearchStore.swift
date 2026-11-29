import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// Forge issue/PR search for the composer's "Add issue or PR" picker.
///
/// Transport follows upstream's `use-forge-search-query.ts`: with
/// `features.forgeSearch` the modern `forge.search.request`; without it the legacy
/// `github_search_request` (COMPAT githubSearchRpc), whose legacy kind spellings and
/// `featuresEnabled` auth fallback are normalized here exactly as upstream normalizes them
/// (`pr` → `change_request`; `github-issue` → `issue`; features disabled means
/// unauthenticated, enabled means authenticated unless `authState` says otherwise).
/// `authState` is opaque on the wire: unrecognised values stay `.unknown`, never a crash.
///
/// IMPLEMENTATION TICKET: docs/tickets/M12-forge-attach-sound.md
@MainActor @Observable
public final class ForgeSearchStore {
    /// `features.forgeSearch` (COMPAT forgeSearch). False means the legacy GitHub RPC.
    public private(set) var supportsForgeSearch = false
    /// Last transport failure, for the picker's error state. Response-level `error`
    /// fields come back inside the payload instead (upstream shows those in place).
    public private(set) var error: String?

    private let client: any DaemonClient

    public init(client: any DaemonClient) {
        self.client = client
    }

    /// One search, normalized across both transports. Returns nil only on transport
    /// failure, with `error` set; a daemon-reported failure returns its payload.
    public func search(
        cwd: String, query: String, kinds: [ForgeSearchItem.Kind]? = nil, limit: Int = 20
    ) async -> ForgeSearchResult? {
        do {
            if supportsForgeSearch {
                let response = try await client.send(
                    ForgeSearchRequest(
                        cwd: cwd, query: query, limit: limit,
                        kinds: kinds?.map(\.wireValue)))
                error = nil
                return ForgeSearchResult(
                    items: response.items,
                    authState: ForgeAuthState(raw: response.authState?.stringValue) ?? .unauthenticated,
                    error: response.error)
            }
            let response = try await client.send(
                GitHubSearchRequest(
                    cwd: cwd, query: query, limit: limit,
                    kinds: kinds?.map(\.legacyWireValue)))
            error = nil
            let featuresEnabled = response.featuresEnabled ?? response.githubFeaturesEnabled ?? true
            let authState: ForgeAuthState
            if let wire = response.authState?.stringValue, !wire.isEmpty {
                authState = ForgeAuthState(raw: wire) ?? .unauthenticated
            } else {
                authState = featuresEnabled ? .authenticated : .unauthenticated
            }
            return ForgeSearchResult(
                items: response.items, authState: authState, error: response.error)
        } catch {
            self.error = forgeSearchErrorText(error)
            return nil
        }
    }

    // MARK: HostSession handoff

    /// Called once per `server_info`; the capability is read here and nowhere else.
    internal func serverInfoChanged(_ info: ServerInfo?) {
        guard let info else { return }
        supportsForgeSearch = info.hasFeature("forgeSearch")
    }
}

/// The normalized search outcome both transports produce.
public struct ForgeSearchResult: Sendable, Hashable {
    public var items: [ForgeSearchItem]
    public var authState: ForgeAuthState
    public var error: String?

    public init(items: [ForgeSearchItem], authState: ForgeAuthState, error: String?) {
        self.items = items
        self.authState = authState
        self.error = error
    }
}

// MARK: - Pasted forge references

/// One issue or change request named by a URL in the composer, upstream `ForgeRef`
/// (`packages/app/src/git/forge-refs.ts`). The kind is the forge-neutral pair the picker row and
/// the composer attachment use, so `key` is upstream's `forgeRefKey` and
/// `ForgeSearchItem.id` spelling.
public struct ForgeRef: Sendable, Hashable {
    public enum Kind: String, Sendable, Hashable {
        case issue
        case changeRequest = "change_request"
    }

    public var kind: Kind
    public var number: Int

    public init(kind: Kind, number: Int) {
        self.kind = kind
        self.number = number
    }

    /// `kind:number`, matching `ForgeSearchItem.id` and the forge pill's identity.
    public var key: String { "\(kind.rawValue):\(number)" }
}

/// Finds issue and change-request URLs in composer text that belong to the checkout's remote,
/// upstream `extractForgeRefs`. Route syntax mirrors the client forge registry: GitHub
/// (`/pull/`, `/issues/`), GitLab (`/-/merge_requests/`, `/-/issues/`) and the Gitea family
/// (`/pulls/`, `/issues/`). A known cloud host restricts matching to its own forge; a
/// self-hosted host accepts every grammar, as upstream does while its forge is unresolved.
///
/// Gotchas from the upstream history (`2e8bced70`, `a8ebd390f`, `4a5716360`):
/// - Every cloud host alias counts, so an `ssh.github.com` remote still matches `github.com`
///   links (`a8ebd390f`, hardening in `4a5716360`).
/// - Trailing sentence punctuation is stripped before parsing, and the whole URL's route must
///   belong to the remote's repository path, not merely the same host.
/// - A number is a positive integer followed by `/` or the end: `1oops`, `0` and `-1` do not
///   match. Matches keep text order and are deduplicated by kind and number.
/// - A known cloud host only applies its own grammar: a `/pulls/` link on GitHub is not a
///   Gitea reference.
public enum ForgeRefExtractor {
    /// The issue/change-request URLs matching `remoteUrl`, in text order, deduplicated.
    public static func extractForgeRefs(
        from text: String?, remoteUrl: String?
    ) -> [ForgeRef] {
        guard let target = remoteTarget(remoteUrl),
            let body = text?.trimmingCharacters(in: .whitespacesAndNewlines),
            !body.isEmpty,
            let pattern = try? NSRegularExpression(
                pattern: #"https?://[^\s<>"'`)\]]+"#, options: [.caseInsensitive])
        else { return [] }

        var refs: [ForgeRef] = []
        var seen = Set<String>()
        let matches = pattern.matches(
            in: body, range: NSRange(body.startIndex..<body.endIndex, in: body))
        for match in matches {
            guard let range = Range(match.range, in: body) else { continue }
            var raw = String(body[range])
            // The URL regex cannot know where a sentence ends; upstream strips the punctuation.
            while let last = raw.last, ".,;:!".contains(last) { raw.removeLast() }
            guard let url = URL(string: raw),
                let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
                let host = url.host, target.webHosts.contains(normalizeHost(host))
            else { continue }
            let pathname = url.path
            guard !pathname.isEmpty else { continue }

            // The first registered forge grammar that matches wins, as upstream's module loop.
            outer: for forge in forges
            where (target.forgeIds?.contains(forge.id) ?? true) {
                for reference in forge.references {
                    guard
                        let ref = parseReferencePath(
                            pathname, repoPath: target.repoPath, reference: reference)
                    else { continue }
                    if seen.insert(ref.key).inserted { refs.append(ref) }
                    break outer
                }
            }
        }
        return refs
    }

    // MARK: Registry

    private struct ForgeRoute: Sendable {
        var id: String
        var cloudHosts: [String]
        var references: [Reference]
    }

    private struct Reference: Sendable {
        var kind: ForgeRef.Kind
        var infix: String
    }

    /// Mirrors upstream's `CLIENT_FORGE_LOGIC_MODULES` order and `urlGrammar.referencePaths`.
    private static let forges: [ForgeRoute] = [
        ForgeRoute(
            id: "github", cloudHosts: ["github.com", "ssh.github.com"],
            references: [
                Reference(kind: .changeRequest, infix: "/pull/"),
                Reference(kind: .issue, infix: "/issues/"),
            ]),
        ForgeRoute(
            id: "gitlab", cloudHosts: ["gitlab.com"],
            references: [
                Reference(kind: .changeRequest, infix: "/-/merge_requests/"),
                Reference(kind: .issue, infix: "/-/issues/"),
            ]),
        ForgeRoute(
            id: "gitea", cloudHosts: ["gitea.com"],
            references: giteaFamilyReferences),
        ForgeRoute(
            id: "forgejo", cloudHosts: [], references: giteaFamilyReferences),
        ForgeRoute(
            id: "codeberg", cloudHosts: ["codeberg.org"],
            references: giteaFamilyReferences),
    ]

    private static let giteaFamilyReferences = [
        Reference(kind: .changeRequest, infix: "/pulls/"),
        Reference(kind: .issue, infix: "/issues/"),
    ]

    // MARK: Matching

    private struct RemoteTarget: Sendable {
        var webHosts: Set<String>
        var repoPath: String
        /// Known cloud forge ids, or nil for a self-hosted host (every grammar applies).
        var forgeIds: Set<String>?
    }

    private struct RemoteLocation: Sendable {
        var host: String
        var path: String
    }

    private static func remoteTarget(_ remoteUrl: String?) -> RemoteTarget? {
        guard let remoteUrl, let remote = parseRemoteLocation(remoteUrl) else { return nil }
        var webHosts: Set<String> = [remote.host]
        var forgeIds = Set<String>()
        for forge in forges {
            let cloudHosts = forge.cloudHosts.map { normalizeHost($0) }
            guard cloudHosts.contains(remote.host) else { continue }
            forgeIds.insert(forge.id)
            webHosts.formUnion(cloudHosts)
        }
        return RemoteTarget(
            webHosts: webHosts, repoPath: remote.path,
            forgeIds: forgeIds.isEmpty ? nil : forgeIds)
    }

    private static func parseRemoteLocation(_ raw: String) -> RemoteLocation? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // scp form (`git@host:owner/repo.git`) has no scheme; parse it first so an
        // `ssh://git@host:22/x` remote is not mistaken for it.
        if !trimmed.contains("://") {
            guard let at = trimmed.firstIndex(of: "@"),
                let colon = trimmed[trimmed.index(after: at)...].firstIndex(of: ":")
            else { return nil }
            let host = normalizeHost(String(trimmed[trimmed.index(after: at)..<colon]))
            let path = normalizeRemotePath(String(trimmed[trimmed.index(after: colon)...]))
            guard isValidHost(host), let path else { return nil }
            return RemoteLocation(host: host, path: path)
        }

        guard let url = URL(string: trimmed),
            let scheme = url.scheme?.lowercased(),
            scheme == "http" || scheme == "https" || scheme == "ssh",
            let rawHost = url.host,
            let path = normalizeRemotePath(url.path)
        else { return nil }
        let host = normalizeHost(rawHost)
        guard isValidHost(host) else { return nil }
        return RemoteLocation(host: host, path: path)
    }

    private static func parseReferencePath(
        _ pathname: String, repoPath: String, reference: Reference
    ) -> ForgeRef? {
        let prefix = "/\(repoPath)\(reference.infix)"
        guard pathname.lowercased().hasPrefix(prefix.lowercased()) else { return nil }
        let suffix = pathname.dropFirst(prefix.count)
        let digits = suffix.prefix { $0.isNumber }
        guard !digits.isEmpty else { return nil }
        let rest = suffix.dropFirst(digits.count)
        guard rest.isEmpty || rest.first == "/" else { return nil }
        guard let number = Int(digits), number > 0 else { return nil }
        return ForgeRef(kind: reference.kind, number: number)
    }

    private static func normalizeHost(_ host: String) -> String {
        var normalized = host.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while normalized.hasSuffix(".") { normalized.removeLast() }
        return normalized
    }

    private static func normalizeRemotePath(_ path: String) -> String? {
        var normalized = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while normalized.hasPrefix("/") { normalized.removeFirst() }
        while normalized.hasSuffix("/") { normalized.removeLast() }
        if normalized.hasSuffix(".git") { normalized.removeLast(4) }
        return normalized.isEmpty ? nil : normalized
    }

    private static func isValidHost(_ host: String) -> Bool {
        guard let first = host.first, let last = host.last,
            first.isASCII, last.isASCII,
            first.isLetter || first.isNumber, last.isLetter || last.isNumber
        else { return false }
        return host.allSatisfy { character in
            character.isASCII
                && (character.isLetter || character.isNumber || character == "."
                    || character == "_" || character == "-")
        }
    }
}

/// One readable line for an error.
private func forgeSearchErrorText(_ error: Error) -> String {
    if let error = error as? LocalizedError, let description = error.errorDescription {
        return description
    }
    return String(describing: error)
}
