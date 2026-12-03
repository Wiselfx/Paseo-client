#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// One History row: the agent's title and subtitle, its age or archived badge, the context menu
/// (Open, Rename…, Copy resume command, Copy agent id, then the destructive verb) and the
/// trailing swipe action.
struct HistoryRow: View {
    let row: HistoryModel.Row
    /// True while an archived agent is being unarchived for opening; the badge becomes progress.
    let isUnarchiving: Bool
    let onOpen: () -> Void
    let onRename: () -> Void
    let onCopyResume: () -> Void
    let onCopyID: () -> Void
    let onArchive: () -> Void
    let onDelete: () -> Void

    var body: some View {
        // The whole row is the hit target, trailing age/badges/spinner included: ListRow's own
        // button wraps only its title column, so HistoryRow supplies one button around both.
        Button(action: onOpen) {
            HStack(spacing: 0) {
                ListRow(title: row.title, subtitle: row.subtitle)
                trailing
            }
            .contentShape(.rect)
        }
        .buttonStyle(.paseoRow)
        .panelRow()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.archived ? "Archived agent, \(row.title)" : row.title)
        // The pending flag, subtitle and age are on screen for every row, so VoiceOver hears them.
        .accessibilityValue(
            [pendingLabel, row.subtitle, row.date.map(PaseoFormat.relative)]
                .compactMap { $0 }.formatted())
        .accessibilityIdentifier("history.row.\(row.id)")
        .contextMenu { menu }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if row.archived {
                Button(role: .destructive, action: onDelete) {
                    Label("Delete", systemImage: "trash")
                }
            } else {
                Button(role: .destructive, action: onArchive) {
                    Label("Archive", systemImage: "archivebox")
                }
            }
        }
    }

    @ViewBuilder private var trailing: some View {
        if isUnarchiving {
            InlineProgress()
                .padding(.trailing, Space.lg)
        } else {
            VStack(alignment: .trailing, spacing: Space.xs) {
                if row.archived {
                    Text("Archived")
                        .font(.paseo(.caption2, weight: .semibold))
                        .foregroundStyle(Palette.tertiaryInk)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, 2)
                        .background(Palette.chip, in: .capsule)
                }
                // Upstream `agentList.badges.pending`: requests waiting on the user.
                if let pendingLabel = pendingLabel {
                    Text(verbatim: pendingLabel)
                        .font(.paseo(.caption2, weight: .semibold))
                        .foregroundStyle(Palette.warning)
                        .padding(.horizontal, Space.sm)
                        .padding(.vertical, 2)
                        .background(Palette.warning.opacity(0.14), in: .capsule)
                }
                // `2m ago`, `yesterday`: `PaseoFormat` owns the wording (UX-SPEC §0.2).
                Text(row.date.map(PaseoFormat.relative) ?? "")
                    .font(.paseo(.codeCaption))
                    .foregroundStyle(Palette.captionInk)
            }
            .padding(.trailing, Space.lg)
        }
    }

    /// "N pending" while permission requests wait on the user. The daemon already flags the agent
    /// for attention; this says how much is waiting, as upstream's History row badges do.
    private var pendingLabel: String? {
        let count = row.agent.pendingPermissions.count
        guard count > 0 else { return nil }
        return "\(count) pending"
    }

    @ViewBuilder private var menu: some View {
        Button(action: onOpen) {
            Label("Open", systemImage: "arrow.up.forward.app")
        }
        Button(action: onRename) {
            Label("Rename…", systemImage: "pencil")
        }
        Button(action: onCopyResume) {
            Label("Copy resume command", systemImage: "doc.on.doc")
        }
        Button(action: onCopyID) {
            Label("Copy agent ID", systemImage: "doc.on.doc")
        }
        Divider()
        if row.archived {
            Button(role: .destructive, action: onDelete) {
                Label("Delete permanently", systemImage: "trash")
            }
        } else {
            Button(role: .destructive, action: onArchive) {
                Label("Archive agent", systemImage: "archivebox")
            }
        }
    }
}
#endif
