#if canImport(UIKit)
import Foundation
import PaseoStore

/// The forge setup step a host is missing, when the daemon reports it on the PR status payload
/// (`authState`). Copy-only; nothing is run remotely.
///
/// Forge-aware: the brand, CLI and sign-in command come from `Recipe`, a small mirror of the
/// shared forge manifest (`packages/protocol/src/forge-manifest.ts`). A forge with no known CLI
/// (an unknown/third-party forge a newer daemon reports to this client) shows neutral guidance,
/// never GitHub-branded.
enum ForgeSetupIssue: Equatable {
    case cliMissing(forge: String)
    case unauthenticated(forge: String)

    /// `computeForgeSetupAction` (`packages/app/src/git/diff-pane.tsx`): the exact next step for
    /// the workspace's forge, or nil when nothing is actionable (authenticated, no remote, error).
    /// A daemon without `features.forgeProviders` cannot drive a non-GitHub forge, so no setup
    /// callout is offered for one.
    static func resolve(
        forge: String?, providersSupported: Bool, authState: ForgeAuthState?
    ) -> ForgeSetupIssue? {
        let id = normalize(forge)
        if id.lowercased() != "github", !providersSupported { return nil }
        switch authState {
        case .cliMissing: return .cliMissing(forge: id)
        case .unauthenticated: return .unauthenticated(forge: id)
        default: return nil
        }
    }

    /// `normalizeForge` (`forge.ts`): absent or empty means GitHub (old daemons never send a
    /// forge); any other id is preserved so an unknown forge degrades to neutral copy.
    static func normalize(_ raw: String?) -> String {
        let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "github" : trimmed
    }

    var forge: String {
        switch self {
        case .cliMissing(let forge), .unauthenticated(let forge): forge
        }
    }

    /// `buildForgeSetupMessage`: the callout copy names the exact next step for whichever forge
    /// backs the workspace. `remoteHost` only reaches a command whose recipe asks for it.
    func title(remoteHost: String?) -> String {
        guard let recipe = Recipe.forForge(forge) else {
            return "Set up \(forge) on this host to use its features."
        }
        switch self {
        case .cliMissing:
            return "Install the \(recipe.cli) CLI to use \(recipe.brandLabel) features."
        case .unauthenticated:
            return "Run \(recipe.signInCommand(remoteHost: remoteHost)) to use \(recipe.brandLabel) features."
        }
    }

    /// The commands to run on the host. Only GitHub ships known installer commands; for every
    /// other forge the copy names the CLI and this list stays empty until a sign-in is due.
    func commands(remoteHost: String?) -> [String] {
        guard let recipe = Recipe.forForge(forge) else { return [] }
        switch self {
        case .cliMissing:
            guard forge.lowercased() == "github" else { return [] }
            return ["brew install gh", "sudo apt install gh", "gh auth login"]
        case .unauthenticated:
            return [recipe.signInCommand(remoteHost: remoteHost)]
        }
    }

    /// The hostname of a git remote URL (ssh, https or scp-style), or nil.
    static func host(ofRemote remote: String) -> String? {
        var s = remote
        for prefix in ["ssh://", "https://", "http://", "git@"] where s.hasPrefix(prefix) {
            s = String(s.dropFirst(prefix.count))
        }
        if let at = s.firstIndex(of: "@") { s = String(s[s.index(after: at)...]) }
        if let end = s.firstIndex(where: { $0 == "/" || $0 == ":" }) {
            s = String(s[..<end])
        }
        let host = s.trimmingCharacters(in: .whitespaces)
        return host.isEmpty ? nil : host
    }

    /// One forge's sign-in recipe, mirroring `FORGE_DEFINITIONS` in the shared manifest. A forge
    /// absent from the manifest keeps `nil` and renders neutral.
    private struct Recipe {
        let brandLabel: String
        let cli: String
        let command: String
        /// Set only when the command must be pointed at a self-hosted host (`--hostname` on
        /// GitLab). GitHub's plain `gh auth login` prompts for the host itself and must not
        /// receive one; the tea family has no such flag.
        let hostnameFlag: String?

        static func forForge(_ id: String) -> Recipe? {
            switch id.lowercased() {
            case "github":
                Recipe(brandLabel: "GitHub", cli: "gh", command: "gh auth login", hostnameFlag: nil)
            case "gitlab":
                Recipe(brandLabel: "GitLab", cli: "glab", command: "glab auth login", hostnameFlag: "--hostname")
            case "gitea":
                Recipe(brandLabel: "Gitea", cli: "tea", command: "tea login add", hostnameFlag: nil)
            case "forgejo":
                Recipe(brandLabel: "Forgejo", cli: "tea", command: "tea login add", hostnameFlag: nil)
            case "codeberg":
                Recipe(brandLabel: "Codeberg", cli: "tea", command: "tea login add", hostnameFlag: nil)
            default:
                nil
            }
        }

        func signInCommand(remoteHost: String?) -> String {
            guard let hostnameFlag, let remoteHost, !remoteHost.isEmpty else { return command }
            return "\(command) \(hostnameFlag) \(remoteHost)"
        }
    }
}
#endif
