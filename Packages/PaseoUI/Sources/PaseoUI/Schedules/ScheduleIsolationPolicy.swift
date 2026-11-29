#if canImport(UIKit)
import PaseoStore

/// Resolves the schedule editor's worktree-isolation state over the directory's value types, so
/// the resolution order can be tested without a view or a live host. Upstream resolves the
/// schedule's `cwd` against its project list (`repoRoot`/`isGit`), which still contains a
/// project whose workspaces are all archived; the workspace directory mirrors that with
/// `projects` alongside the open `workspaces`.
enum ScheduleIsolationPolicy {
    /// The project kind for `cwd`: an open workspace at that directory first (a worktree
    /// workspace carries the kind of its own directory), then the project whose root is that
    /// directory. That second lookup is what keeps a project with no open workspace (archived
    /// runs) recognisable as git. Nil when the directory knows no such target yet.
    static func targetKind(
        cwd: String, workspaces: [WorkspaceDescriptor], projects: [WorkspaceProjectDescriptor]
    ) -> WorkspaceProjectKind? {
        if let workspace = workspaces.first(where: { $0.cwd == cwd }) {
            return workspace.projectKind
        }
        return projects.first(where: { $0.projectRootPath == cwd })?.projectKind
    }

    /// Isolation applies only to a git target on a host that can create worktrees.
    static func canUseWorktree(
        cwd: String, workspaces: [WorkspaceDescriptor],
        projects: [WorkspaceProjectDescriptor], supportsWorkspaceOptions: Bool
    ) -> Bool {
        supportsWorkspaceOptions
            && targetKind(cwd: cwd, workspaces: workspaces, projects: projects) == .git
    }

    /// What a save sends. A stored worktree choice is preserved until the directory is known,
    /// so a save during the first load does not downgrade it; once the directory is known and
    /// the target cannot use a worktree, it reads as local, as upstream does.
    static func effective(
        stored: ScheduleIsolation, canUseWorktree: Bool, hasLoaded: Bool
    ) -> ScheduleIsolation {
        guard stored == .worktree else { return .local }
        if canUseWorktree || !hasLoaded { return .worktree }
        return .local
    }
}
#endif
