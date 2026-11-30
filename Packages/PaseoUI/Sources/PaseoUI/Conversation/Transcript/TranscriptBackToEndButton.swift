#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// "Back to the end": offered once you are more than a screen from the end of the content
/// (D1 §3), and drawn only while you are interacting. It fades and scales in from 0.9 through
/// `Motion.fade` when a scroll begins, fades out `BackToEndState.restDuration` after the scroll
/// came to rest, and comes back with the next scroll while you are still away from the end.
/// Tapping it turns follow back on at once. Hidden, it stays in place and takes no touch, so
/// nothing else moves when it comes and goes.
///
/// **Placement.** `ChatScreen` hosts it as an overlay on the whole screen, after the bottom
/// chrome's `safeAreaInset`, and hands it the anchors the chrome publishes (`BackToEndAnchors`).
/// It is centred horizontally and sits `gap` above the top of the composer (card, menu or queue)
/// or of the tracks pills when there are any, so it follows the keyboard and the composer's growth
/// with no inset arithmetic. Two earlier homes were wrong. Above the bottom bar through an
/// alignment guide, it was hosted by `safeAreaBar`, whose host does not hit-test outside the
/// bar's own frame, so every touch landed on the transcript. As an overlay on the transcript it
/// worked, but "above the bar" included the tracks strip, which is always mounted at one pill's
/// height, so with no pill the circle floated about 50 pt above the card. Hit testing here is the
/// button's own 44 pt frame: the overlay's other pixels belong to nobody.
///
/// **VoiceOver and Switch Control** cannot reach a control that fades away, and a screen reader's
/// scroll ends with no finger to wake it, so with either on the button stays up for as long as it
/// is offered (the header does the same, `ChatTopChrome.pinned`).
struct TranscriptBackToEndButton: View {
    let controller: ChatController
    let anchors: BackToEndAnchors

    /// Between the circle and what it clears.
    private static let gap = Space.md
    private static let diameter: CGFloat = 44

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOverEnabled
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControlEnabled

    var body: some View {
        let state = controller.backToEnd
        let offered = state.isShowing && !controller.find.isOpen
        let shows = offered && (state.isAwake || voiceOverEnabled || switchControlEnabled)
        GeometryReader { proxy in
            Button {
                controller.returnToEnd()
            } label: {
                Image(systemName: "arrow.down")
                    .font(.glyph(.regular, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 34, height: 34)
                    .frame(width: Self.diameter, height: Self.diameter)
                    .background(Palette.panel, in: .circle)
                    .overlay {
                        Circle().strokeBorder(Palette.cardBorder, lineWidth: 1)
                    }
                    .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
                    .frame(width: Self.diameter, height: Self.diameter)
                    .contentShape(.rect)
            }
            .buttonStyle(BackToEndPressStyle())
            .composerControlProbe("backToEnd")
            .opacity(shows ? 1 : 0)
            .scaleEffect(shows || reduceMotion ? 1 : 0.9)
            .allowsHitTesting(shows)
            .animation(Motion.fade.resolved(reduceMotion: reduceMotion), value: shows)
            .accessibilityHidden(!shows)
            .accessibilityIdentifier("transcript.backToEnd")
            .accessibilityLabel("Back to the end")
            // Centred; its bottom `gap` above the clearance. Before the chrome has reported, it
            // sits at the bottom of the overlay, hidden anyway (nothing is offered pre-layout).
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .padding(.top, topInset(in: proxy))
        }
        // The rest timer: keyed on the state's generation, so a new scroll (or anything that
        // restarts the rest) cancels it, and leaving the screen does too.
        .task(id: state.restGeneration) {
            await hideAfterRest(generation: state.restGeneration)
        }
    }

    /// The circle's top edge, in the overlay's space.
    private func topInset(in proxy: GeometryProxy) -> CGFloat {
        guard let clearance = anchors.clearanceTop(in: proxy) else {
            return max(proxy.size.height - Self.diameter - Self.gap, 0)
        }
        return max(clearance - Self.gap - Self.diameter, 0)
    }

    /// Puts the button to sleep once scrolling has been at rest for the rest period.
    private func hideAfterRest(generation: Int) async {
        let state = controller.backToEnd
        guard state.isShowing, state.isAwake, !state.isScrolling else { return }
        try? await Task.sleep(for: BackToEndState.restDuration)
        guard !Task.isCancelled else { return }
        var next = controller.backToEnd
        if next.restElapsed(generation: generation) { controller.backToEnd = next }
    }
}
#endif
