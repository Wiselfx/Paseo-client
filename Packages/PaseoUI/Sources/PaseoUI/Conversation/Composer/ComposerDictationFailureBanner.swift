#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Upstream `message.dictation.failed`: "Dictation failed: {{error}}", with `retry` and, for a
/// recording that still has buffered audio, discard (DV9). Discard drops the recording and the
/// partial text it wrote into the draft; Retry replays the buffered audio.
struct ComposerDictationFailureBanner: View {
    let failure: DictationController.Failure
    let onRetry: () -> Void
    let onDiscard: () -> Void

    var body: some View {
        InlineBanner(
            .failure, title: failure.title, message: failure.message, systemImage: "mic.slash",
            secondaryAction: ("Discard", onDiscard), action: ("Retry dictation", onRetry))
            .accessibilityIdentifier("composer.dictation.failed")
    }
}
#endif
