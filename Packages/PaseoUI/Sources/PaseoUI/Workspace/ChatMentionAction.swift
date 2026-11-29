#if canImport(UIKit)
import Foundation
import Observation
import PaseoProtocol
import SwiftUI

/// "Mention in chat" for the workspace panel's pages: inserts `@relative/path ` into the composer on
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

/// One "Add to chat" request. The id keeps two requests for the same path distinct, so the
/// composer's `onChange` fires on the second press even though the path did not change.
struct WorkspaceFileRequest: Equatable, Identifiable {
    let id: Int
    let path: String
}

/// A workspace file referenced from the composer without uploading its bytes. Upstream's
/// `createWorkspaceFileAttachment` (`packages/app/src/attachments/workspace-file.ts`) normalizes
/// the path the same way and turns the pill into a text attachment at submit:
/// `title` is the file name, `text` is `Workspace file: <path>`.
struct WorkspaceFileAttachment: Equatable, Sendable {
    let path: String

    init(path: String) {
        var normalized = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.hasPrefix("./") { normalized.removeFirst(2) }
        self.path = normalized
    }

    var fileName: String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// What rides the send: no upload, a text attachment the daemon expands in the prompt.
    var agentAttachment: AgentAttachment {
        .text(AgentAttachment.TextAttachment(text: "Workspace file: \(path)", title: fileName))
    }
}

extension AgentAttachment {
    /// The workspace path of a workspace-file attachment, or nil for any other text attachment.
    /// The pill and its spoken label read it; the wire shape stays upstream's (`type: "text"`).
    var workspaceFilePath: String? {
        guard case .text(let text) = self,
            let firstLine = text.text.split(
                separator: "\n", maxSplits: 1, omittingEmptySubsequences: false
            ).first,
            firstLine.hasPrefix("Workspace file: ")
        else { return nil }
        return String(firstLine.dropFirst("Workspace file: ".count))
    }
}

extension EnvironmentValues {
    /// The composer consumes "Add to chat" requests through this same object the panel calls.
    @Entry var chatMentionAction: ChatMentionAction?
}
#endif
