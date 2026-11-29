#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The slash-command and @-mention menus over a draft's card, before its agent exists. Mirrors
/// `ComposerMenus`: the one draft composer piece that reads the text on every keystroke, because
/// it needs the query, and nothing else in the composer does.
struct DraftComposerMenus: View {
    let draft: DraftSession
    let session: HostSession
    let menus: DraftMenus
    @Binding var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let text = draft.text
        let slash = ComposerSlash.query(in: text)
        let commandTarget = draft.commandTarget(catalog: session.agentControl)
        let mention = ChatMentions.query(in: text)
        // A slash query with an incomplete draft still opens the menu: it names the pick that is
        // missing instead of silently listing nothing (upstream #5594).
        let showsSlash = slash != nil
        // While commands are still loading, hold the menu closed until the wait is over; the
        // answer usually paints within a frame, and a spinner row would flash (upstream #5594 /
        // `useLoadingRevealed`). An idle menu (the first frame after "/" opens it, before the
        // task runs) is held too, so it cannot draw an empty card.
        let commandMenuReady =
            menus.phase == .ready || (menus.phase == .loading && menus.loadingRevealed)
        let showsSlashMenu = showsSlash && commandMenuReady
        let taskTarget: DraftCommandTarget? = showsSlash ? commandTarget : nil
        let showsMentions =
            mention != nil
            && (!menus.mentionMatches.isEmpty || menus.mentionIndex.isBuilding)
        VStack(alignment: .leading, spacing: 0) {
            if showsSlashMenu {
                SlashMenu(
                    phase: menus.phase,
                    matches: ComposerSlash.filtered(menus.commands, query: slash),
                    error: menus.commandError,
                    emptyMessage: menus.emptyMessage(for: commandTarget),
                    onPick: { command in
                        draft.text = "/" + command.name + " "
                        focused = true
                    })
                .padding(.bottom, 6)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
            if showsMentions {
                MentionMenu(
                    rows: menus.mentionMatches, isBuilding: menus.mentionIndex.isBuilding
                ) { row in
                    menus.handleMentionPick(row, draft: draft)
                    focused = true
                }
                .padding(.bottom, 6)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(Motion.feedback.resolved(reduceMotion: reduceMotion), value: showsSlashMenu)
        .animation(Motion.feedback.resolved(reduceMotion: reduceMotion), value: showsMentions)
        .onChange(of: showsSlash, initial: true) { _, isOpen in
            menus.setMenuOpen(isOpen)
        }
        // The draft's commands belong to the config it would create an agent with: ask when the
        // menu opens, and again when a pick changes the config.
        .task(id: taskTarget) {
            guard showsSlash else { return }
            menus.loadCommands(target: commandTarget, session: session, draftId: draft.draftId)
        }
        .onChange(of: mention, initial: true) { _, query in
            menus.handleMentionQuery(query, session: session, workspaceId: draft.workspaceId)
        }
        // Moving a draft to another workspace keeps this composer alive; the file index must
        // switch with it, including when the popover is open at the moment of the move.
        .onChange(of: draft.workspaceId) { _, _ in
            menus.handleMentionQuery(mention, session: session, workspaceId: draft.workspaceId)
        }
    }
}
#endif
