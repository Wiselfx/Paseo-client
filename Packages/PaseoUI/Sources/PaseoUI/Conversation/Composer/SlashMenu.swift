#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import SwiftUI
import UIKit

/// The slash-command menu body. Both composers draw it: the conversation passes its controller's
/// matched rows and keeps the quiet empty menu, a draft passes its `DraftMenus` matches and a
/// sentence naming the pick it is missing.
struct SlashMenu: View {
    let phase: SlashCommandPhase
    /// The rows to list, already matched to the typed query: the conversation adds its own client
    /// commands and matches each name or alias by substring, a draft lists the daemon's commands.
    let matches: [AgentSlashCommand]
    let error: String?
    /// Shown when no row matches. Nil draws nothing.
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
        // A failed load takes the whole menu, client rows included: upstream's error state
        // returns no options, so a Paseo action can never run hidden behind an error
        // (`use-agent-autocomplete.ts:379-394`).
        if let error {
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
