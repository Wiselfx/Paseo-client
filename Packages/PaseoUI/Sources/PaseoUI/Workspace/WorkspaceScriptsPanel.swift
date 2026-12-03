#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The workspace's configured scripts as a panel floating over the terminal stage: a 44 pt strip
/// at rest, opening to a panel capped at 40% of the stage.
///
/// It is an overlay, not a row under the stage. Scripts arriving, a row being added or removed,
/// or a row expanding therefore never change the terminal's frame — the measured grid never moves
/// and the PTY is never resized by the scripts.
struct WorkspaceScriptsPanel: View {
    let scripts: [WorkspaceScript]
    let workspaceId: String
    /// Ids of the workspace's current terminals, so a row only offers "View" for one that exists.
    let terminalIds: Set<String>
    let busy: Set<String>
    let isLoading: Bool
    let supportsTunnels: Bool
    let tunnelStore: ScriptTunnelStore
    /// 40% of the stage's height, measured by the terminal page.
    let maxPanelHeight: CGFloat
    let onOpenService: (URL) -> Void
    let onShowTerminal: (String) -> Void
    let onToggle: (WorkspaceScript) -> Void
    let onRestart: (WorkspaceScript) -> Void

    /// The resting state: only the strip is up, so the terminal keeps its bottom line. Tapping
    /// the strip opens the capped panel.
    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var runningCount: Int {
        scripts.count { $0.lifecycle == .running }
    }

    private var summary: String {
        var parts = [
            scripts.count == 1 ? "1 script" : "\(PaseoFormat.integer(scripts.count)) scripts"
        ]
        if runningCount > 0 {
            parts.append("\(PaseoFormat.integer(runningCount)) running")
        }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            Button(action: toggle) {
                HStack(spacing: Space.sm) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.up")
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(Palette.secondaryInk)
                    Text(summary)
                        .font(.paseo(.footnote, weight: .medium))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                    Spacer(minLength: Space.sm)
                    if isLoading {
                        InlineProgress()
                    } else if !busy.isEmpty {
                        StatusDot(.running)
                    }
                }
                .padding(.horizontal, Space.lg)
                .frame(minHeight: TerminalChrome.hit)
                .contentShape(.rect)
            }
            .buttonStyle(.paseoRow)
            .accessibilityLabel(Text(isExpanded ? "Hide scripts" : "Show scripts"))
            .accessibilityValue(Text(summary))
            if isExpanded {
                WorkspaceScriptsSection(
                    scripts: scripts,
                    workspaceId: workspaceId,
                    terminalIds: terminalIds,
                    busy: busy,
                    isLoading: isLoading,
                    supportsTunnels: supportsTunnels,
                    tunnelStore: tunnelStore,
                    onOpenService: onOpenService,
                    onShowTerminal: onShowTerminal,
                    onToggle: onToggle,
                    onRestart: onRestart
                )
                .frame(
                    maxHeight: maxPanelHeight > 0
                        ? max(0, maxPanelHeight - TerminalChrome.hit) : nil)
            }
        }
        .background(Palette.panel)
        .overlay(alignment: .top) { ClaudeDivider() }
        .animation(Motion.disclosure.resolved(reduceMotion: reduceMotion), value: isExpanded)
    }

    private func toggle() {
        isExpanded.toggle()
    }
}
#endif
