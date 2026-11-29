#if canImport(UIKit)
import SwiftUI

/// The subagents sheet's bottom action: archive every finished child at once. Upstream
/// (`subagents/track.tsx`, `ArchiveFinishedRow`) names the action, shows `completed/total` while
/// it runs, and turns into `Retry (failed/total)` after failures; the press is disabled while
/// the sequential archives run.
struct SubagentArchiveFinishedBar: View {
    let state: SubagentArchive.FinishedState
    /// A single-row archive is in flight and would collide with the bulk one.
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ClaudeDivider()
            Button(action: action) {
                HStack(spacing: Space.sm) {
                    Image(systemName: "archivebox")
                        .font(.glyph(.small, weight: .medium))
                        .accessibilityHidden(true)
                    Text(title)
                        .font(.paseo(.callout))
                        .lineLimit(1)
                    Spacer(minLength: Space.sm)
                    if case .archiving(let completed, let total) = state {
                        Text("\(completed)/\(total)")
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.secondaryInk)
                            .monospacedDigit()
                    }
                }
                .foregroundStyle(Palette.ink)
                .padding(.horizontal, Space.lg)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isDisabled || state.isArchiving)
            .accessibilityIdentifier("subagents.archiveFinished")
        }
        .background(Palette.panel)
    }

    private var title: String {
        switch state {
        case .failed(let failed, let total): "Retry (\(failed)/\(total))"
        case .idle, .archiving: "Archive finished subagents"
        }
    }
}
#endif
