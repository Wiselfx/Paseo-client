#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The slash-command menu body.
struct SlashMenu: View {
    let controller: ChatController
    let query: String
    let onPick: (AgentSlashCommand) -> Void

    var body: some View {
        ComposerMenuContainer(accessibilityIdentifier: "composer.slashMenu") {
            Group {
                switch controller.slashState {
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
        let commands = controller.filteredSlashCommands(for: query)
        // A failed load takes the whole menu, client rows included: upstream's error state
        // returns no options, so a Paseo action can never run hidden behind an error
        // (`use-agent-autocomplete.ts:379-394`).
        if let error = controller.slashError {
            Text(error)
                .font(.paseo(.caption))
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(2)
                .padding(.horizontal, 14)
                .frame(minHeight: 46)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if commands.isEmpty {
            // Upstream shows an empty status row whenever nothing is left to list
            // (`withEmptyStatus`: "No commands found").
            Text("No commands found")
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            ScrollView(.vertical) {
                // Lazy: a bare "/" lists every command and skill, and only about six fit.
                LazyVStack(spacing: 0) {
                    ForEach(commands) { command in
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
