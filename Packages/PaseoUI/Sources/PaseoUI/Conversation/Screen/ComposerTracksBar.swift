#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The strip of tracks above the composer (`app/src/panels/agent-tracks.tsx` `AgentTracks`):
/// background work, the task list, subagents and the workspace diff stat, in that order.
///
/// A pill appears only when it has something to say, and the strip scrolls sideways when the pills
/// outgrow the width, so no pill is clipped on a phone. Plugin pills are deliberately absent: the
/// app does not render plugin-provided surfaces.
///
/// The strip itself is always mounted and always the height of one pill, pills or not: pills come
/// and go every turn, and the strip is part of the composer's safe-area inset, so a bar that
/// shrank when its last pill left would move the transcript's bottom edge mid-turn. Upstream fixed
/// the same thing (commit `ca6b54fc2`: "The inset is now reserved whenever the agent has an active
/// composer.").
struct ComposerTracksBar: View {
    @Bindable var store: ConversationStore
    let controller: ChatController

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let diffStat = workspaceDiffStat
        let tasks = store.currentTasks
        let signature = pillSignature(diffStat: diffStat, tasks: tasks)
        ScrollView(.horizontal) {
            HStack(spacing: Space.sm) {
                if store.backgroundWork.hasRunningItems {
                    BackgroundWorkTrackPill(count: store.backgroundWork.items.count) {
                        controller.sheet = .backgroundWork
                    }
                }
                if let tasks, !tasks.isEmpty {
                    AgentTaskTrackPill(tasks: tasks)
                }
                SubagentPill(store: store, controller: controller)
                if let diffStat {
                    WorkspaceDiffTrackPill(
                        additions: diffStat.additions, deletions: diffStat.deletions
                    ) {
                        controller.onOpenChanges?()
                    }
                }
            }
            // A pill arriving or leaving reflows the strip as one disclosure, keyed to a plain
            // Int bitmask of the four conditions; the strip's fixed height keeps the inset still.
            .animation(
                Motion.disclosure.resolved(reduceMotion: reduceMotion), value: signature)
            // One pill's height (36 + 2 × Space.xs), empty or not, so the inset never changes.
            .frame(minHeight: Metrics.hitSize)
            // "Back to the end" clears the pills when there are any (zero width when there are none).
            .anchorPreference(key: BackToEndAnchorKey.self, value: .bounds) {
                BackToEndAnchors(pills: $0)
            }
            .padding(.horizontal, Space.lg)
        }
        .scrollIndicators(.hidden)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("composer.tracks")
        .composerControlProbe("composer.tracks")
    }

    /// A plain bitmask of which pills are present, so the strip animates one disclosure when the
    /// set changes and nothing when a pill's contents merely update.
    private func pillSignature(
        diffStat: WorkspaceDiffStat?, tasks: [TimelineItem.TodoList.Todo]?
    ) -> Int {
        var signature = 0
        if store.backgroundWork.hasRunningItems { signature |= 1 }
        if let tasks, !tasks.isEmpty { signature |= 2 }
        if hasSubagents { signature |= 4 }
        if diffStat != nil { signature |= 8 }
        return signature
    }

    private var hasSubagents: Bool {
        let managed = controller.session.subagents(of: store.agentId)
        let visible = store.subagents.items.filter {
            !controller.hiddenSubagentIds.contains($0.id)
        }
        return !visible.isEmpty || !managed.isEmpty
    }

    /// The working tree's stat from the workspace directory's live row summary, not the panel's
    /// checkout: the pill shows a count without the panel having opened. Nil when there is no
    /// change to show.
    private var workspaceDiffStat: WorkspaceDiffStat? {
        guard
            let workspaceId = store.workspaceId,
            let stat = controller.session.workspaceDirectory.workspace(id: workspaceId)?.diffStat,
            stat.additions > 0 || stat.deletions > 0
        else { return nil }
        return stat
    }
}
#endif
