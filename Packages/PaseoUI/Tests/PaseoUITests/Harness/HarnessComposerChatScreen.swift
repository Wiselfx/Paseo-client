import PaseoStore
import SwiftUI

@testable import PaseoUI

/// Which backdrop the harness draws behind the composer.
///
/// `production` is the real `ComposerUnderBlur`. `wash50` and `lead28` reproduce the two earlier
/// implementations (the one on main before this change, and the original 28 pt lead) so a single
/// run can report the bug and the fix side by side. Production never uses the harness copies.
enum HarnessComposerBackdrop: String, CaseIterable {
    /// The original: material starting 28 pt above the bar, no canvas wash.
    case lead28
    /// The state before this change: material stopped at the bar, washed 50 % with the canvas.
    case wash50
    /// The real `ComposerUnderBlur` in the branch under test.
    case production
}

/// The bottom chrome's frame, recorded for the harness after layout. Inert outside the test host.
/// The geometry callback may run off the main actor, so the one value is written without
/// isolation; only the harness (on the main thread) reads it.
enum HarnessComposerProbe {
    /// The chrome (tracks strip plus composer) in window coordinates: the transcript's bottom
    /// inset top, and the top edge the backdrop must not cross.
    nonisolated(unsafe) static var chromeFrame: CGRect?
}

/// The transcript framed the way `ChatScreen` frames it: the real `TranscriptView` with the real
/// bottom chrome (tracks strip, composer and its backdrop) added as a SwiftUI `safeAreaInset`,
/// exactly the arrangement in `ChatScreen.bottomChrome`.
struct HarnessComposerChatScreen: View {
    let store: ConversationStore
    let controller: ChatController
    let topBar: CGFloat
    var backdrop: HarnessComposerBackdrop = .production

    @State private var focused = false

    var body: some View {
        TranscriptView(store: store, controller: controller)
            .safeAreaInset(edge: .top, spacing: 0) {
                Color.clear.frame(height: topBar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    ComposerTracksBar(store: store, controller: controller)
                    ComposerView(
                        mode: .conversation, store: store, controller: controller,
                        focused: $focused, fieldLineLimit: ComposerFieldLimit.unmeasured)
                }
                .background(alignment: .bottom) { backdropView }
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { frame in
                    HarnessComposerProbe.chromeFrame = frame
                }
            }
            // The shell's card is the chat canvas ("No background here: the shell's rounded card
            // is the canvas", ChatScreen). Paint it here, or the transcript and the backdrop are
            // measured over the test host's black/white window background instead of the app.
            .background(Palette.background.ignoresSafeArea())
    }

    @ViewBuilder private var backdropView: some View {
        switch backdrop {
        case .lead28: HarnessLeadBackdrop()
        case .wash50: HarnessWashBackdrop()
        case .production: ComposerUnderBlur()
        }
    }
}

/// The original `ComposerUnderBlur`, before the lead was removed.
struct HarnessLeadBackdrop: View {
    private static let lead: CGFloat = 28

    var body: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.7), location: 0.35),
                        .init(color: .black, location: 0.7),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
            .padding(.top, -Self.lead)
            .ignoresSafeArea(.container, edges: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// `ComposerUnderBlur` as it stood on main before this change: material stopped at the bar's top
/// edge, washed with the canvas at 50 % in dark.
struct HarnessWashBackdrop: View {
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Rectangle()
            .fill(.ultraThinMaterial)
            .overlay {
                Rectangle()
                    .fill(Palette.background.opacity(colorScheme == .dark ? 0.5 : 0))
            }
            .mask {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.7), location: 0.35),
                        .init(color: .black, location: 0.7),
                    ],
                    startPoint: .top, endPoint: .bottom)
            }
            .ignoresSafeArea(.container, edges: .bottom)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
