#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One saved agent profile: its icon, name, a provider/model/mode/thinking summary, optional
/// notes, and a menu with edit, duplicate, reorder and remove. The summary is resolved here from
/// the catalogue, so only a row whose inputs changed re-runs those lookups.
struct AgentProfileRow: View {
    let profile: AgentProfile
    let catalog: AgentControlStore
    let isFirst: Bool
    let isLast: Bool
    /// False while search results are filtered: order is not the stored order, so moving is off.
    let canReorder: Bool
    let onEdit: () -> Void
    let onDuplicate: () -> Void
    let onMove: (Int) -> Void
    let onMoveToTop: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let summary = AgentProfileSummary.line(profile, catalog: catalog)
        HStack(alignment: .top, spacing: Space.md) {
            Button(action: onEdit) {
                HStack(alignment: .top, spacing: Space.md) {
                    ProfileGlyph(
                        icon: profile.icon, provider: profile.provider, catalog: catalog)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name)
                            .font(.paseo(.body))
                            .lineLimit(1)
                            .accessibilityIdentifier("settings.profiles.name.\(profile.id)")
                        Text(summary)
                            .font(.paseo(.codeCaption))
                            .foregroundStyle(Palette.secondaryInk)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let notes = profile.notes, !notes.isEmpty {
                            Text(notes)
                                .font(.paseo(.footnote))
                                .foregroundStyle(Palette.secondaryInk)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(profile.name), \(summary)")
            .accessibilityHint("Edit profile")

            actions
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, 9)
        .frame(minHeight: 56)
    }

    private var actions: some View {
        Menu {
            Button {
                onEdit()
            } label: {
                Label("Edit profile", systemImage: "pencil")
            }
            .accessibilityIdentifier("settings.profiles.edit.\(profile.id)")

            Button {
                onDuplicate()
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            .accessibilityIdentifier("settings.profiles.duplicate.\(profile.id)")

            if canReorder, !isFirst || !isLast {
                Divider()
                if !isFirst {
                    Button {
                        Haptics.light()
                        onMove(-1)
                    } label: {
                        Label("Move up", systemImage: "arrow.up")
                    }
                    .accessibilityIdentifier("settings.profiles.move.up.\(profile.id)")
                }
                if !isLast {
                    Button {
                        Haptics.light()
                        onMove(1)
                    } label: {
                        Label("Move down", systemImage: "arrow.down")
                    }
                    .accessibilityIdentifier("settings.profiles.move.down.\(profile.id)")
                }
                if !isFirst {
                    Button {
                        Haptics.light()
                        onMoveToTop()
                    } label: {
                        Label("Move to top", systemImage: "arrow.up.to.line")
                    }
                    .accessibilityIdentifier("settings.profiles.move.top.\(profile.id)")
                }
            }

            Divider()

            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Remove", systemImage: "trash")
            }
            .accessibilityIdentifier("settings.profiles.delete.\(profile.id)")
        } label: {
            Image(systemName: "ellipsis")
                .font(.glyph(.regular, weight: .regular))
                .foregroundStyle(Palette.tertiaryInk)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel("Actions for \(profile.name)")
        .accessibilityIdentifier("settings.profiles.menu.\(profile.id)")
    }
}
#endif
