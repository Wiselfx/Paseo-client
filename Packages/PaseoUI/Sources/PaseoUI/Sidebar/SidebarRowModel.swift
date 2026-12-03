#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// Everything a workspace row draws, as plain values (R-2): the row skips its body when this is
/// equal. Built per realized row from the directory pass's shared `SidebarDerivations`.
struct SidebarRowModel: Equatable {
    let workspace: WorkspaceDescriptor
    let title: String
    let statusKind: StatusDot.State
    let selected: Bool
    /// Select mode is up: the row leads with a checkbox and a tap toggles it (SA15).
    let isSelectionMode: Bool
    /// This row is checked in select mode.
    let bulkSelected: Bool
    let attention: Bool
    let manuallyUnread: Bool
    let hidden: Bool
    /// The most recently active agent of the workspace; a tap opens it.
    let firstAgentId: String?
    /// An archive is waiting on the host's worktree check: the row shows its quiet pending style
    /// and ignores presses (upstream 7454db9b0d).
    let isArchivePending: Bool
    /// Agents whose turn is running: the row's `Stop agent` action cancels them.
    let runningAgentIds: [String]
    let branchText: String
    /// The project's name while the sidebar groups by status: the rows are hoisted out of their
    /// project sections, so each row carries the project it belongs to. Nil in the other groupings.
    let projectName: String?
    /// The compact age ("5m"), nil without an activity stamp.
    let ageText: String?
    let showBranch: Bool
    let showDiffStats: Bool
    let showPRBadge: Bool
    /// The change request's CI, nil when hidden or unknown.
    let checkSummary: SidebarCheckSummary?
    /// Whether the checks item draws its outcome word beside the glyph.
    let showCheckLabel: Bool
    /// The one running service to name, nil when none is running or the item is hidden.
    let serviceSummary: SidebarServiceSummary?
    let labelDefinitions: [WorkspaceLabelDefinition]
    let scriptDots: [SidebarScriptDot]
    let scriptDotsLabel: String
    let supportsPinning: Bool
    let supportsLabels: Bool
    let labelCatalog: [WorkspaceLabelDefinition]
}
#endif
