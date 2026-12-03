#if canImport(UIKit)
import Observation
import PaseoStore
import SwiftUI
import UIKit

extension ChatController {
    // MARK: Mentions

    /// The open workspace's checkout (same pattern as the inline image loader).
    var mentionCheckout: CheckoutStore? {
        guard let workspaceId = store.agent?.workspaceId,
            let descriptor = session.workspaceDirectory.workspace(id: workspaceId)
        else { return nil }
        return session.checkout(for: descriptor)
    }

    /// Builds the file index once, then filters locally.
    func loadMentionIndexIfNeeded() async {
        guard let checkout = mentionCheckout else { return }
        await mentionIndex.build(using: checkout.files)
        // A cancelled debounce does not stop the build it started (cancel only shows at the
        // awaits), so the newest query would otherwise match an empty or half-built index.
        // Wait the shared build out; a cancelled waiter leaves it to its successor.
        while mentionIndex.isBuilding {
            if Task.isCancelled { return }
            try? await Task.sleep(for: .milliseconds(20))
        }
        if let query = ChatMentions.query(in: store.draft) {
            mentionMatches = mentionIndex.matches(query: query, recent: recentMentions)
        }
    }

    /// The mention popover's debounce, driven by the composer's draft observer. A bare `@`
    /// (empty query) is a mention too: it opens on recents and shallow rows at once, which is
    /// what the index's empty-query ranking already returns.
    func handleMentionQuery(_ query: String?) {
        mentionDebounce?.cancel()
        guard let query else {
            mentionMatches = []
            return
        }
        let needsIndex = mentionIndex.rows.isEmpty
        mentionDebounce = Task { [weak self] in
            if needsIndex { await self?.loadMentionIndexIfNeeded() }
            if !query.isEmpty { try? await Task.sleep(for: .milliseconds(150)) }
            guard !Task.isCancelled, let self else { return }
            self.mentionMatches = self.mentionIndex.matches(
                query: query, recent: self.recentMentions)
        }
    }

    func handleMentionPick(_ row: MentionIndexRow) {
        Haptics.selection()
        if row.isDirectory {
            // Drill in: keep the popover open, token becomes `@path/`.
            replaceMentionToken(with: row.path + "/")
        } else {
            // Quote every path (upstream `formatQuotedFileMentionPath`) and drop the `@`:
            // upstream's `applyFileMentionReplacement` replaces `@query` with the quoted path,
            // so the draft becomes `"README.md"`, not `@"README.md"`.
            replaceMentionToken(with: ChatMentions.quotedPath(row.path) + " ", keepingAt: false)
            recentMentions.removeAll { $0 == row.path }
            recentMentions.insert(row.path, at: 0)
            if recentMentions.count > 8 { recentMentions.removeLast() }
        }
    }

    /// Replaces the trailing `@token` with `replacement`. Drill-in keeps the `@` (`@dir/`) so
    /// the menu stays open and filters by path; a file pick drops it, matching upstream's
    /// `applyFileMentionReplacement` (the `@` is part of the replaced range).
    func replaceMentionToken(with replacement: String, keepingAt: Bool = true) {
        let text = store.draft
        guard let at = text.lastIndex(of: "@") else { return }
        let before = text[..<at]
        store.draft = String(before) + (keepingAt ? "@" : "") + replacement
    }

}
#endif
