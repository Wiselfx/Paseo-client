#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The dictation mic: ink on `chip`, and a filled ink circle while it listens (no accent on a
/// control, §0.1). The draft and the live conversation draw the same control.
///
/// It no longer takes the input level (E1 §2.4): the composer's body read `DictationController
/// .level`, which changes on every audio buffer, so SwiftUI re-evaluated the whole composer at
/// 30 Hz. The level now reaches the screen only through the waveform's own `Canvas`.
struct ComposerMicButton: View {
    let isListening: Bool
    /// False when the host cannot start dictation (offline, or it reports the feature off or
    /// unready). Upstream `computeIsDictationStartEnabled` disables the mic rather than letting
    /// a tap record nothing; the neutral plate mirrors the unavailable primary button.
    var isEnabled: Bool = true
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: isListening ? "mic.fill" : "mic")
                .font(.glyph(.regular, weight: .medium))
                .frame(width: ComposerMetrics.controlSize, height: ComposerMetrics.controlSize)
                .composerControlProbe("composer.mic.visual")
                .foregroundStyle(glyphColor)
                .background(isListening ? Palette.ink : Palette.chip, in: .circle)
                .frame(width: ComposerMetrics.hitSize, height: ComposerMetrics.hitSize)
                .contentShape(.rect)
                .composerControlProbe("composer.mic.hit")
        }
        .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
        .disabled(!isEnabled)
        .accessibilityLabel(isListening ? "Stop dictation" : "Dictate")
        .accessibilityIdentifier("composer.dictate")
    }

    /// Ink while usable; the neutral tertiary ink when the host has disabled the control.
    private var glyphColor: Color {
        if isListening { return Palette.background }
        return isEnabled ? Palette.ink : Palette.tertiaryInk
    }
}
#endif
