#if canImport(UIKit)
import Foundation
import PaseoProtocol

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
#endif
