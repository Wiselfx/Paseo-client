#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Drains queued attention intents and hands them to the app's notification layer, in its own
/// body: the shell and the root never observe the attention queue (R5 §4.6).
///
/// The delivery itself is a closure so PaseoUI does not depend on the app's notification
/// coordinator; `HostShellView` supplies it, and the simulator harness leaves it a no-op.
struct AttentionDelivery: ViewModifier {
    let session: HostSession
    let scenePhase: ScenePhase
    let deliver: @MainActor ([AttentionIntent]) async -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { deliverNow() }
            .onChange(of: session.attention.pending) { _, _ in deliverNow() }
            .onChange(of: scenePhase) { _, _ in deliverNow() }
    }

    /// Drains queued attention intents and hands them to the notification layer. Runs on every
    /// change, on appear, and when the app returns to the foreground.
    @MainActor private func deliverNow() {
        let intents = session.attention.drain()
        guard !intents.isEmpty else { return }
        // Sound cues (M12): foreground only, and AttentionCenter already dropped the agent the
        // user is looking at.
        if scenePhase == .active {
            SoundCuePlayer.shared.playCues(for: intents)
        }
        Task { await deliver(intents) }
    }
}
#endif
