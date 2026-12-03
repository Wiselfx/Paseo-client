#if canImport(UIKit)
import Observation
import PaseoStore
import SwiftUI
import UIKit

extension ChatController {
    // MARK: Find

    func openFind(anchor: String?) {
        Haptics.selection()
        guard !find.isOpen else { return }
        find.anchor = anchor
        find.isOpen = true
    }

    func closeFind() {
        Haptics.selection()
        find.isOpen = false
        find.reset()
        store.search.clear()
    }

    /// The match currently on screen; nil when the results are empty.
    var findLocation: AgentTimelineSearchRequest.Location? {
        let locations = store.search.locations
        guard find.index < locations.count else { return nil }
        return locations[find.index]
    }

    /// Steps to the next or previous match and wraps at both ends (upstream `chat-find/model.ts`
    /// `navigate`: `(index + length) % length`). Stepping is reading, so the tail is let go.
    func stepFind(_ delta: Int) {
        let count = store.search.locations.count
        guard count > 0 else { return }
        find.index = FindNavigation.wrapped(find.index, delta: delta, count: count)
        requestFindScroll(backward: delta < 0)
    }

    /// Asks the transcript to bring the current match into view. A repeat of the same match (one
    /// result, or a step after the reader scrolled away) scrolls again.
    func requestFindScroll(backward: Bool = false) {
        guard let location = findLocation else { return }
        if isFollowing { isFollowing = false }
        find.jump = FindJump(seq: location.seq, role: location.role, backward: backward)
    }

    func flash(_ seq: Int) {
        find.flash = seq
        let captured = seq
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            if find.flash == captured { find.flash = nil }
        }
    }

    func scheduleSearch(_ query: String) {
        find.task?.cancel()
        find.task = nil
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            store.search.clear()
            return
        }
        find.task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            await self.store.search.search(trimmed)
            self.find.index = 0
            self.requestFindScroll()
        }
    }

}
#endif
