#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The strip of tracks above the composer (`app/src/panels/agent-tracks.tsx` `AgentTracks`):
/// background work, the task list, subagents and the workspace diff stat, in that order.
///
/// A pill appears only when it has something to say, and the strip scrolls sideways when the pills
/// outgrow the width, so no pill is clipped on a phone. Plugin pills are deliberately absent: the
/// app does not render plugin-provided surfaces.
struct ComposerTracksBar: View {
    @Bindable var store: ConversationStore
    let controller: ChatController

    var body: some View {
        let diffStat = workspaceDiffStat
        let tasks = store.currentTasks
        if store.backgroundWork.hasRunningItems
            || !(tasks?.isEmpty ?? true)
            || SubagentPill.hasItems(store: store, controller: controller)
            || diffStat != nil
        {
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
                .padding(.horizontal, Space.lg)
            }
            .scrollIndicators(.hidden)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("composer.tracks")
        }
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
