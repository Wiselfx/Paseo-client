#if canImport(UIKit)
import Observation
import SwiftUI

/// "Add to chat" for the workspace panel's pages: inserts `@relative/path ` into the composer on
/// screen (see `ShellView`). The shell creates one for its lifetime and installs its handler at
/// startup, the same way it wires `ShellDrawer`.
///
/// A class rather than an environment closure: the environment compares it by identity, so the
/// pages that read it update only when the object changes, never because a closure was re-created.
///
/// Two actions share it. `perform` is the shell's text mention (a review or comment excerpt).
/// `attach` is "Add to chat" for a workspace file: upstream attaches a `workspace_file` pill to the
/// focused chat's draft instead of writing `@path` into its text
/// (`packages/app/src/panels/use-add-file-to-chat.ts`), so the composer on screen consumes the
/// request and adds the pill.
@MainActor
@Observable
final class ChatMentionAction {
    /// Installed by the shell once it appears; nil until then, which makes a mention a no-op.
    var perform: ((String) -> Void)?
    /// The last workspace file "Add to chat" asked for; the composer consumes it and clears it.
    var requestedWorkspaceFile: WorkspaceFileRequest?

    private var requestCount = 0

    func callAsFunction(_ text: String) {
        perform?(text)
    }

    /// "Add to chat" from a file row or the file viewer: attach the file, never type its path.
    func attach(_ relativePath: String) {
        let file = WorkspaceFileAttachment(path: relativePath)
        guard !file.path.isEmpty else { return }
        requestCount += 1
        requestedWorkspaceFile = WorkspaceFileRequest(id: requestCount, path: file.path)
    }
}

extension EnvironmentValues {
    /// The composer consumes "Add to chat" requests through this same object the panel calls.
    @Entry var chatMentionAction: ChatMentionAction?
}
#endif
