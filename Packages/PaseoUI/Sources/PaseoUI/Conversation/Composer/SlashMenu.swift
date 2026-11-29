#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI
import UIKit

/// The slash-command menu body. Both composers draw it: the conversation passes its controller's
/// state and keeps the quiet empty menu, a draft passes its `DraftMenus` and a sentence naming the
/// pick it is missing.
struct SlashMenu: View {
    let phase: SlashCommandPhase
    /// Every command the daemon listed, unfiltered.
    let commands: [AgentSlashCommand]
    /// The typed command token after the slash, if the menu is open.
    let query: String?
    let error: String?
    /// Shown when no row matches. Nil keeps the conversation's behavior: nothing is drawn unless
    /// there were commands to say did not match.
    let emptyMessage: String?
    let onPick: (AgentSlashCommand) -> Void

    var body: some View {
        ComposerMenuContainer(accessibilityIdentifier: "composer.slashMenu") {
            Group {
                switch phase {
                case .loading:
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Loading commands…")
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 46)
                    .frame(maxWidth: .infinity, alignment: .leading)
                case .ready:
                    readyRows
                case .idle:
                    EmptyView()
                }
            }
        }
    }

    @ViewBuilder private var readyRows: some View {
        let matches = ComposerSlash.filtered(commands, query: query)
        if let error, commands.isEmpty {
            Text(error)
                .font(.paseo(.caption))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(2)
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if matches.isEmpty {
            if let emptyMessage {
                Text(emptyMessage)
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if !commands.isEmpty {
                Text("No matching commands")
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 40)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            ScrollView(.vertical) {
                // Lazy: a bare "/" lists every command and skill, and only about six fit.
                LazyVStack(spacing: 0) {
                    ForEach(matches) { command in
                        SlashCommandRow(command: command) { onPick(command) }
                    }
                }
            }
            .frame(maxHeight: 276)
            .scrollIndicators(.hidden)
        }
    }
}
#endif
