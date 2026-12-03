#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// A managed subagent: ordinary agent row plus the detach and archive actions. Upstream shows the
/// action cluster always on compact form factors (a phone) and on hover on desktop
/// (`subagents-track.tsx`, `actionsAlwaysVisible`), so the buttons are visible here; the context
/// menu carries the same actions for a long press.
///
/// The row is two real buttons around the action cluster (the nested button is why it was once
/// a tap gesture): the leading content and the trailing chevron both open the agent, and the
/// padding sits inside them so the whole row stays tappable.
struct ManagedSubagentRow: View {
    let agent: AgentSnapshot
    let providerLabel: String
    let canDetach: Bool
    let isDetaching: Bool
    /// A bulk archive is running: its sequential lifecycle calls would collide with these.
    let actionsDisabled: Bool
    let onOpen: (String) -> Void
    let onDetach: () -> Void
    let onArchive: () -> Void

    var body: some View {
        HStack(spacing: Space.md) {
            Button {
                onOpen(agent.id)
            } label: {
                HStack(spacing: Space.md) {
                    StatusDot(status)
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.paseo(.callout, weight: .semibold))
                            .foregroundStyle(Palette.ink)
                            .lineLimit(1)
                        Text(providerLabel)
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.secondaryInk)
                            .lineLimit(1)
                        // The dot is colour-only and hidden from VoiceOver; the word is the
                        // status everyone can perceive (and it matches ProviderSubagentRow).
                        Text(statusLabel)
                            .font(.paseo(.caption))
                            .foregroundStyle(Palette.tertiaryInk)
                            .lineLimit(1)
                            // Spoken once, as the button's value, not again in its label.
                            .accessibilityHidden(true)
                    }
                    Spacer(minLength: Space.sm)
                }
                .padding(.leading, Space.lg)
                .frame(minHeight: Metrics.rowCardMinHeight)
                .contentShape(.rect)
            }
            .buttonStyle(.paseoPress)
            .accessibilityValue(statusLabel)
            if canDetach {
                if isDetaching {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: Metrics.codeIconSize, height: Metrics.codeIconSize)
                        // Same outer box as the button it replaces, so the row does not reflow.
                        .frame(width: Metrics.hitSize, height: Metrics.hitSize)
                        .accessibilityLabel("Detaching")
                } else {
                    Button(action: onDetach) {
                        Image(systemName: "person.badge.minus")
                            .font(.glyph(.regular, weight: .medium))
                            .foregroundStyle(Palette.secondaryInk)
                            .frame(width: Metrics.codeIconSize, height: Metrics.codeIconSize)
                            .frame(width: Metrics.hitSize, height: Metrics.hitSize)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.paseoPress)
                    .disabled(actionsDisabled)
                    .opacity(actionsDisabled ? 0.4 : 1)
                    .accessibilityLabel("Detach \(title)")
                    .accessibilityIdentifier("subagents.detach")
                }
            }
            Button(action: onArchive) {
                Image(systemName: "archivebox")
                    .font(.glyph(.regular, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(width: Metrics.codeIconSize, height: Metrics.codeIconSize)
                    .frame(width: Metrics.hitSize, height: Metrics.hitSize)
                    .contentShape(.rect)
            }
            .buttonStyle(.paseoPress)
            .disabled(actionsDisabled)
            .opacity(actionsDisabled ? 0.4 : 1)
            .accessibilityLabel("Archive \(title)")
            .accessibilityIdentifier("subagents.archive")
            Button {
                onOpen(agent.id)
            } label: {
                Image(systemName: "chevron.right")
                    .font(.glyph(.small, weight: .semibold))
                    .foregroundStyle(Palette.tertiaryInk)
                    .padding(.trailing, Space.lg)
                    .frame(minHeight: 56)
                    .contentShape(.rect)
            }
            .buttonStyle(.paseoPress)
            // The leading button already names this action; the chevron only extends its target.
            .accessibilityHidden(true)
        }
        .contextMenu {
            Button("Open agent", systemImage: "arrow.up.right.square") {
                onOpen(agent.id)
            }
            if canDetach {
                Button("Detach", systemImage: "person.badge.minus", action: onDetach)
                    .disabled(actionsDisabled)
            }
            Button("Archive", systemImage: "archivebox", action: onArchive)
                .disabled(actionsDisabled)
        }
    }

    private var title: String {
        let trimmed = agent.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? "New agent" : trimmed
    }

    /// The status switch's word, so VoiceOver and colour-blind readers get the state.
    private var statusLabel: String {
        switch status {
        case .attention: "Needs permission"
        case .failed: "Failed"
        case .running: "Running"
        case .unread: "Finished"
        case .idle: "Idle"
        }
    }

    /// The same dot the panel's agent rows use: attention first, then the lifecycle status.
    private var status: StatusDot.State {
        switch agent.attention {
        case .permission: return .attention
        case .error: return .failed
        case .finished: return .unread
        case .unknown, nil: break
        }
        return switch agent.status {
        case .running: .running
        case .error: .failed
        case .initializing, .idle, .closed, .unknown: .idle
        }
    }
}
#endif
