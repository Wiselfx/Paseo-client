#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Extracted pieces

/// The slash-command and mention menus over the card. The one composer view that reads the draft
/// on every keystroke: it needs the query, and nothing else in the composer does.
struct ComposerMenus: View {
    let store: ConversationStore
    let controller: ChatController
    let recall: ComposerRecall
    @Binding var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let text = store.draft
        // A recalled message is sent as it was; its leading `/command` must not open the picker
        // (upstream `ComposerAutocompleteBinding`: `show && !recall.isShowing(userInput)`).
        let showsAutocomplete = !recall.isShowing(text)
        let slash = showsAutocomplete ? controller.slashQuery(in: text) : nil
        let mentionOpen = showsAutocomplete && ChatMentions.query(in: text) != nil
        let showsMentions =
            mentionOpen && (!controller.mentionMatches.isEmpty || controller.mentionIndex.isBuilding)
        VStack(alignment: .leading, spacing: 0) {
            if let slash {
                SlashMenu(
                    phase: controller.slashState,
                    matches: controller.filteredSlashCommands(for: slash),
                    error: controller.slashError,
                    emptyMessage: "No commands found",
                    onPick: { command in
                        // A client command runs at once, as upstream's autocomplete selection does.
                        if controller.runClientSlashCommand(named: command.name) { return }
                        store.draft = "/" + command.name + " "
                        focused = true
                    })
                .padding(.bottom, 6)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
            if showsMentions {
                MentionMenu(
                    rows: controller.mentionMatches, isBuilding: controller.mentionIndex.isBuilding
                ) { row in
                    controller.handleMentionPick(row)
                    focused = true
                }
                .padding(.bottom, 6)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(Motion.feedback.resolved(reduceMotion: reduceMotion), value: slash != nil)
        .animation(Motion.feedback.resolved(reduceMotion: reduceMotion), value: showsMentions)
    }
}
#endif
