#if canImport(UIKit)
import PaseoProtocol
import SwiftUI

/// One saved terminal profile: name, the launch command summary and the move, edit and delete
/// controls. The summary shows the raw command, including any prompt sentinel, exactly as the
/// stored profile reads (upstream's `TerminalProfileRow`).
struct TerminalProfileRow: View {
    let profile: TerminalProfile
    let isFirst: Bool
    let isLast: Bool
    let onMove: (Int) -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        Button(action: onEdit) {
            HStack(spacing: Space.md) {
                Image(systemName: "terminal")
                    .font(.glyph(.regular, weight: .light))
                    .foregroundStyle(Palette.tertiaryInk)
                    .frame(width: 22)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                        .accessibilityIdentifier("settings.terminalProfiles.name.\(profile.id)")
                    Text(commandText)
                        .font(.paseo(.codeCaption))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.right")
                    .font(.glyph(.small, weight: .semibold))
                    .foregroundStyle(Palette.tertiaryInk)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: 56)
            .contentShape(.rect)
        }
        .buttonStyle(.paseoRow)
        .accessibilityLabel("Edit \(profile.name)")
        .accessibilityIdentifier("settings.terminalProfiles.edit.\(profile.id)")
        .accessibilityAction(named: "Move up") {
            guard !isFirst else { return }
            Haptics.light()
            onMove(-1)
        }
        .accessibilityAction(named: "Move down") {
            guard !isLast else { return }
            Haptics.light()
            onMove(1)
        }
        .contextMenu {
            Button("Move up", systemImage: "arrow.up") {
                Haptics.light()
                onMove(-1)
            }
            .disabled(isFirst)
            Button("Move down", systemImage: "arrow.down") {
                Haptics.light()
                onMove(1)
            }
            .disabled(isLast)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Remove", systemImage: "trash")
            }
        }
    }

    private var commandText: String {
        ([profile.command] + (profile.args ?? [])).joined(separator: " ")
    }
}
#endif
