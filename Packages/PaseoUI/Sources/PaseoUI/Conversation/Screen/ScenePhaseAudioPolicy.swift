#if canImport(UIKit)
import SwiftUI

/// What the scene does to live audio when its phase changes.
///
/// Only `.background` stops dictation and voice mode. `.inactive` covers the microphone
/// permission alert, Control Center, Notification Center and the app switcher; treating it as
/// "leave audio" killed a first-ever voice start (its own permission alert) and any lane the
/// moment the user pulled Control Center down. Extracted from `UserActivityWiring` so the
/// harness can read the policy without hosting the screen.
enum ScenePhaseAudioPolicy {
    enum Action: String, Sendable, Equatable {
        case stop
        case keep
    }

    static func action(for phase: ScenePhase) -> Action {
        switch phase {
        case .background:
            return .stop
        case .active, .inactive:
            return .keep
        @unknown default:
            // A future phase must not silently end a recording.
            return .keep
        }
    }
}
#endif
