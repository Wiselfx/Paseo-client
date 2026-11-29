#if canImport(UIKit)
import Foundation
import PaseoStore

/// The terminals a bulk close from the chip rail will close, and the copy the confirmation
/// dialog shows. The rail is horizontal, so the two ordering actions read as "to the left" and
/// "to the right", upstream's desktop wording; upstream's mobile switcher calls the same
/// operations "above" and "below" (`workspace.tabs.menu.closeLeft/closeRight/closeAbove/
/// closeBelow`, en.ts). Terminology: a chip is a tab, as upstream's workspace tabs include
/// terminal tabs.
///
/// Source: `packages/app/src/screens/workspace/workspace-tab-menu.ts` (close-before, close-after,
/// close-others and their first/last/only disabled states); `workspace-bulk-close.ts`
/// (`buildBulkCloseConfirmationMessage`).
struct TerminalBulkClose: Identifiable {
    enum Placement: Equatable {
        /// The chips before the one whose menu opened.
        case before
        /// The chips after it.
        case after
        /// Every chip except it.
        case others
    }

    let id = UUID()
    let placement: Placement
    let terminals: [TerminalInfo]

    var count: Int { terminals.count }

    var title: String {
        switch placement {
        case .before: "Close tabs to the left?"
        case .after: "Close tabs to the right?"
        case .others: "Close other tabs?"
        }
    }

    var message: String {
        let noun = count == 1 ? "terminal" : "terminals"
        return
            "This will close \(count) \(noun). Any running process in a closed terminal will be stopped immediately."
    }

    /// The chips one ordering action targets. An id that is not in the list (a menu opened on a
    /// chip the previous snapshot already dropped) targets nothing.
    static func targets(
        _ placement: Placement, in terminals: [TerminalInfo], selectedId: String
    ) -> [TerminalInfo] {
        guard let index = terminals.firstIndex(where: { $0.id == selectedId }) else { return [] }
        switch placement {
        case .before: return Array(terminals[..<index])
        case .after: return Array(terminals[(index + 1)...])
        case .others: return terminals.filter { $0.id != selectedId }
        }
    }
}
#endif
