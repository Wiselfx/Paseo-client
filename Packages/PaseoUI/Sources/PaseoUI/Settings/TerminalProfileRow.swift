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
            actions
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, 9)
        .frame(minHeight: 56)
    }

    private var commandText: String {
        ([profile.command] + (profile.args ?? [])).joined(separator: " ")
    }

    private var actions: some View {
        HStack(spacing: 0) {
            moveButton(offset: -1, isDisabled: isFirst)
            moveButton(offset: 1, isDisabled: isLast)
            Button(action: onEdit) {
                Image(systemName: "pencil")
                    .font(.glyph(.regular, weight: .light))
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit \(profile.name)")
            .accessibilityIdentifier("settings.terminalProfiles.edit.\(profile.id)")
            Button(action: onDelete) {
                Image(systemName: "trash")
                    .font(.glyph(.regular, weight: .light))
                    .foregroundStyle(Palette.failureInk)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Remove \(profile.name)")
            .accessibilityIdentifier("settings.terminalProfiles.remove.\(profile.id)")
        }
    }

    private func moveButton(offset: Int, isDisabled: Bool) -> some View {
        Button {
            Haptics.light()
            onMove(offset)
        } label: {
            Image(systemName: offset < 0 ? "chevron.up" : "chevron.down")
                .font(.glyph(.regular, weight: .regular))
                .foregroundStyle(isDisabled ? Palette.tertiaryInk.opacity(0.4) : Palette.tertiaryInk)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .accessibilityLabel(offset < 0 ? "Move \(profile.name) up" : "Move \(profile.name) down")
        .accessibilityIdentifier(
            "settings.terminalProfiles.move.\(offset < 0 ? "up" : "down").\(profile.id)")
    }
}
#endif
