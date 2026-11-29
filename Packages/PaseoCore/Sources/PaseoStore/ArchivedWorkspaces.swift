import Foundation
import PaseoProtocol

/// One agent of an archived workspace, as the command center's row lists it.
public struct ArchivedWorkspaceAgent: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String?
    public var provider: String

    public init(id: String, title: String?, provider: String) {
        self.id = id
        self.title = title
        self.provider = provider
    }
}

/// A workspace the user archived, folded from agent history.
///
/// Mirrors upstream `archived-workspaces/internal/group.ts`: history describes a workspace
/// through the agents that lived in it, so the newest agent supplies its name and branch and the
/// latest archive time among the agents is the workspace's archive time.
public struct ArchivedWorkspace: Sendable, Equatable, Identifiable {
    /// `workspaceId` is unique within one host, which is all a `HostSession` holds.
    public var id: String { workspaceId }
    public var workspaceId: String
    public var name: String
    public var projectName: String?
    /// The host's project ID.
    public var projectKey: String?
    public var branch: String?
    /// The latest archive time among its agents.
    public var archivedAt: Date
    /// Its agents in this history page, most recently active first. Never empty.
    public var agents: [ArchivedWorkspaceAgent]

    public init(
        workspaceId: String,
        name: String,
        projectName: String?,
        projectKey: String?,
        branch: String?,
        archivedAt: Date,
        agents: [ArchivedWorkspaceAgent]
    ) {
        self.workspaceId = workspaceId
        self.name = name
        self.projectName = projectName
        self.projectKey = projectKey
        self.branch = branch
        self.archivedAt = archivedAt
        self.agents = agents
    }

    /// True when every whitespace-separated word of `query` occurs in the workspace's name,
    /// project, branch, or one of its agent titles. `query` is expected to be trimmed.
    ///
    /// Word-by-word, not one contiguous substring: upstream's local match
    /// (`searchFieldsMatchClass` → `tokenizeQuery`) requires each token to hit some field, so
    /// "billing totals" finds a "Billing cleanup" workspace with a "Fix totals" agent. Matching
    /// is case- and diacritic-insensitive (`localizedStandardContains`).
    public func matches(_ query: String) -> Bool {
        let tokens = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !tokens.isEmpty else { return false }
        var fields = [name]
        if let projectName { fields.append(projectName) }
        if let branch { fields.append(branch) }
        fields.append(contentsOf: agents.compactMap(\.title))
        return tokens.allSatisfy { token in
            fields.contains { $0.localizedStandardContains(token) }
        }
    }
}

/// Folds agent history into one entry per archived workspace, newest archive first.
///
/// A workspace its host still lists as active is left out, and so is an inactive workspace none
/// of whose agents was archived: the user never put it away (a background workspace, for
/// example). Entries with no workspace cannot describe one and are skipped.
public func groupArchivedWorkspaces(
    entries: [AgentSnapshot],
    placements: [String: ProjectPlacement],
    activeWorkspaceIds: Set<String>
) -> [ArchivedWorkspace] {
    let newestFirst = entries.sorted { activity($0) > activity($1) }
    var byWorkspace: [String: ArchivedWorkspace] = [:]
    var order: [String] = []

    for entry in newestFirst {
        guard let workspaceId = entry.workspaceId,
            !activeWorkspaceIds.contains(workspaceId)
        else { continue }
        let archivedAt = entry.archivedAt.flatMap(PaseoDate.parse)
        let summary = ArchivedWorkspaceAgent(
            id: entry.id, title: entry.title, provider: entry.provider)

        if var existing = byWorkspace[workspaceId] {
            existing.agents.append(summary)
            if let archivedAt, archivedAt > existing.archivedAt {
                existing.archivedAt = archivedAt
            }
            byWorkspace[workspaceId] = existing
            continue
        }

        // The most recent agent describes the workspace: it saw its latest name and branch.
        let placement = placements[entry.id]
        let workspaceName = placement?.workspaceName?.trimmingCharacters(in: .whitespacesAndNewlines)
        byWorkspace[workspaceId] = ArchivedWorkspace(
            workspaceId: workspaceId,
            name: (workspaceName?.isEmpty == false ? workspaceName : nil) ?? lastPathSegment(entry.cwd),
            projectName: placement?.projectName,
            projectKey: placement?.projectKey,
            branch: branch(of: placement),
            // A workspace with no archived agent never entered the list; the sentinel is
            // filtered below and only kept while an archived agent has yet to fold in.
            archivedAt: archivedAt ?? .distantPast,
            agents: [summary])
        order.append(workspaceId)
    }

    return order.compactMap { byWorkspace[$0] }
        .filter { $0.archivedAt > .distantPast }
        .sorted { $0.archivedAt > $1.archivedAt }
}

/// The branch a git checkout is on; nil for a non-git project or when the host omitted the
/// checkout. Upstream reads `checkout.isGit ? checkout.currentBranch : null`.
private func branch(of placement: ProjectPlacement?) -> String? {
    guard let checkout = placement?.checkout, checkout.isGit == true else { return nil }
    return checkout.currentBranch
}

/// The trailing folder of a workspace path, used when the host sent no workspace name.
private func lastPathSegment(_ path: String) -> String {
    let parts = path.split { $0 == "/" || $0 == "\\" }
    return parts.last.map(String.init) ?? path
}

/// `updatedAt`, else `lastUserMessageAt` — the same recency the command center uses.
private func activity(_ agent: AgentSnapshot) -> Date {
    for stamp in [agent.updatedAt, agent.lastUserMessageAt] {
        if let stamp, let date = PaseoDate.parse(stamp) { return date }
    }
    return .distantPast
}
