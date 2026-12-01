#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The live voice row: mute toggle, the "Letting Go" knot, stop/interrupt (upstream wording).
struct VoiceBar: View {
    let voice: VoiceModeSession
    let engine: VoiceAudioEngine
    /// The lane has already ended and the row is only being kept for the gather.
    var isExiting: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: ComposerMetrics.controlFrameSpacing) {
            Button {
                Haptics.selection()
                voice.setMuted(!voice.isMuted)
            } label: {
                Image(systemName: voice.isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.composerControl)
                    // The glyph on the chip is ink, as everywhere else in the composer: white on the
                    // chip's near-white light fill was invisible. Muted keeps white on the red.
                    .foregroundStyle(voice.isMuted ? Palette.onAccent : Palette.ink)
                    .composerDisc(
                        id: "composer.voice.mute",
                        fill: voice.isMuted ? Palette.failureInk : Palette.chip)
            }
            .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
            .accessibilityLabel(voice.isMuted ? "Unmute voice" : "Mute voice")
            .accessibilityIdentifier("composer.voice.mute")
            .disabled(isExiting || voice.phase == .stopping)

            // The knot fills everything between the two circles (E1 §2.3). It reads its levels
            // from the engine's rings at draw time; this view never reads `voice.volume`, so an
            // audio buffer cannot re-evaluate the composer (H1 §3).
            ComposerKnot(
                session: voice.composerKnot,
                level: engine.waveform,
                assistantLevel: engine.assistantWaveform,
                accessibilityValue: accessibilityValue)
                .padding(.horizontal, ComposerMetrics.controlOverhang)
                .accessibilityIdentifier("composer.voice.volume")

            Button {
                Haptics.selection()
                Task { await voice.stop() }
            } label: {
                Image(systemName: "stop.fill")
                    .font(.composerControl)
                    .foregroundStyle(.white)
                    .composerDisc(id: "composer.voice.stop", fill: Palette.failureInk)
            }
            .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
            .accessibilityLabel("Stop realtime voice and interrupt turn")
            .accessibilityIdentifier("composer.voice.stop")
            .disabled(isExiting || voice.phase == .stopping)
        }
        // The circles sit 8 pt from the card's edge, like every other row (E1 §4).
        .padding(.horizontal, -ComposerMetrics.controlOverhang)
    }

    /// VoiceOver's value for the knot. Updated on phase changes only (the view body observes the
    /// session), never per frame.
    private var accessibilityValue: String {
        if isExiting { return "Voice mode off" }
        if voice.isMuted { return "Muted" }
        if voice.isAssistantAudioPlaying || voice.phase == .playing { return "Assistant speaking" }
        if voice.isSpeaking { return "You're speaking" }
        if voice.composerKnot.readyAt == nil { return "Connecting" }
        return "Listening"
    }
}
#endif
