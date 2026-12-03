#if canImport(UIKit)
import PaseoProtocol

/// The outcome of the worktree archive check, split into a value type so the confirmation
/// decision is testable without a host: `isDirty` drives the request's `force` flag and
/// `message` is the warning line.
///
/// Upstream c9ec9863ba sends `force: true` only when the user confirmed the warning for a
/// worktree whose checkout `isDirty === true`. A clean worktree, an unpushed-commits-only
/// warning, or a status that could not be read never force.
struct WorktreeArchiveRisk: Equatable {
    /// The checkout status fields the archive check reads.
    struct Status: Equatable {
        var isDirty: Bool?
        var aheadOfOrigin: Int?
        var aheadBehind: Int?
        /// The working-tree diff's file count, when it is known.
        var uncommittedFiles: Int?

        init(
            isDirty: Bool? = nil, aheadOfOrigin: Int? = nil, aheadBehind: Int? = nil,
            uncommittedFiles: Int? = nil
        ) {
            self.isDirty = isDirty
            self.aheadOfOrigin = aheadOfOrigin
            self.aheadBehind = aheadBehind
            self.uncommittedFiles = uncommittedFiles
        }
    }

    /// Uncommitted work at the check: the host must be asked to force-remove.
    let isDirty: Bool
    /// The line shown in the "Archive worktree?" confirmation.
    let message: String

    /// Evaluates a checkout status. Returns nil when nothing would be lost or the workspace is
    /// not a worktree (no confirmation, no force); `status` nil means the read failed, which
    /// fails closed with a warning that never forces.
    init?(kind: WorkspaceKind, status: Status?) {
        guard kind == .worktree else { return nil }
        guard let status else {
            self.init(isDirty: false, message: "This worktree's status could not be read.")
            return
        }
        let parts = Self.parts(for: status)
        if parts.isEmpty { return nil }
        self.init(isDirty: status.isDirty == true, message: parts.joined(separator: " · "))
    }

    private init(isDirty: Bool, message: String) {
        self.isDirty = isDirty
        self.message = message
    }

    private static func parts(for status: Status) -> [String] {
        var parts: [String] = []
        if status.isDirty == true {
            if let files = status.uncommittedFiles, files > 0 {
                parts.append(files == 1 ? "1 uncommitted file" : "\(files) uncommitted files")
            } else {
                parts.append("Uncommitted changes")
            }
        }
        let unpushed = status.aheadOfOrigin ?? status.aheadBehind ?? 0
        if unpushed > 0 {
            parts.append(unpushed == 1 ? "1 unpushed commit" : "\(unpushed) unpushed commits")
        }
        return parts
    }
}
#endif
