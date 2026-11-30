#if canImport(UIKit)
import SwiftUI

/// The pill that appears when you have scrolled up into history: one tap glides back to the live
/// output. A dot says new output arrived while you were reading. It floats over the grid, so it
/// never changes the terminal's size.
struct TerminalJumpToLatest: View {
    let state: TerminalScrollState

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if state.isScrolledBack {
                Button {
                    Haptics.selection()
                    state.jump()
                } label: {
                    HStack(spacing: Space.xs) {
                        Image(systemName: "arrow.down")
                            .font(.glyph(.small, weight: .semibold))
                        Text("Latest")
                            .font(.subheadline.weight(.semibold))
                        if state.hasNewOutput {
                            Circle()
                                .fill(Palette.accent)
                                .frame(width: 7, height: 7)
                                .transition(.scale.combined(with: .opacity))
                        }
                    }
                    .padding(.horizontal, Space.md)
                    .frame(minHeight: TerminalChrome.hit)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Palette.ink)
                .terminalGlass(.capsule, interactive: true)
                .accessibilityLabel("Jump to latest output")
                .accessibilityValue(state.hasNewOutput ? Text("New output") : Text(""))
                .accessibilityIdentifier("terminal.jumpToLatest")
                .transition(reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
            }
        }
        .animation(Motion.disclosure.resolved(reduceMotion: reduceMotion) ?? Motion.fade.animation, value: state.isScrolledBack)
        .animation(Motion.feedback.resolved(reduceMotion: reduceMotion), value: state.hasNewOutput)
    }
}
#endif
