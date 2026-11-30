#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// The live voice row: mute toggle, live level, stop/interrupt (upstream wording).
struct VoiceBar: View {
    let voice: VoiceModeSession
    let engine: VoiceAudioEngine

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: ComposerMetrics.controlSpacing) {
            Button {
                Haptics.selection()
                voice.setMuted(!voice.isMuted)
            } label: {
                Image(systemName: voice.isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.glyph(.regular, weight: .medium))
                    .frame(width: ComposerMetrics.controlSize, height: ComposerMetrics.controlSize)
                    .composerControlProbe("composer.voice.mute.visual")
                    // The glyph on the chip is ink, as everywhere else in the composer: white on the
                    // chip's near-white light fill was invisible. Muted keeps white on the red.
                    .foregroundStyle(voice.isMuted ? Palette.onAccent : Palette.ink)
                    .background(voice.isMuted ? Palette.failureInk : Palette.chip, in: .circle)
                    .frame(width: ComposerMetrics.hitSize, height: ComposerMetrics.hitSize)
                    .contentShape(.rect)
                    .composerControlProbe("composer.voice.mute.hit")
            }
            .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
            .accessibilityLabel(voice.isMuted ? "Unmute voice" : "Mute voice")
            .accessibilityIdentifier("composer.voice.mute")

            // The live level fills everything between the two circles (E1 §2.3). The bar reads
            // the level from its own ring at draw time; this view never reads `voice.volume`, so
            // an audio buffer cannot re-evaluate the composer (H1 §3).
            LiveWaveform(
                buffer: engine.waveform, isActive: !voice.isMuted,
                barWidth: ComposerMetrics.waveformBarWidth, barGap: ComposerMetrics.waveformBarGap,
                maxBarHeight: ComposerMetrics.waveformHeight,
                tint: meterTint,
                accessibilityText: "Voice volume")
                .accessibilityIdentifier("composer.voice.volume")

            Button {
                Haptics.selection()
                Task { await voice.stop() }
            } label: {
                Image(systemName: "stop.fill")
                    .font(.glyph(.regular, weight: .medium))
                    .frame(width: ComposerMetrics.controlSize, height: ComposerMetrics.controlSize)
                    .composerControlProbe("composer.voice.stop.visual")
                    .foregroundStyle(.white)
                    .background(Palette.failureInk, in: .circle)
                    .frame(width: ComposerMetrics.hitSize, height: ComposerMetrics.hitSize)
                    .contentShape(.rect)
                    .composerControlProbe("composer.voice.stop.hit")
            }
            .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
            .accessibilityLabel("Stop realtime voice and interrupt turn")
            .accessibilityIdentifier("composer.voice.stop")
            .disabled(voice.phase == .stopping)
        }
        // The circles sit 8 pt from the card's edge, like every other row (E1 §4).
        .padding(.horizontal, -ComposerMetrics.controlOverhang)
    }

    /// Server VAD is the only signal that the *daemon* can hear the user; the capture level
    /// itself drives the bar heights. Upstream's `VolumeMeter` shows it as the meter's white
    /// state — dim in silence, bright while the daemon hears speech, dimmer still when muted —
    /// so the row visibly reacts to the daemon rather than only to the local mic.
    private var meterTint: Color {
        if voice.isMuted { return Palette.ink.opacity(0.3) }
        return Palette.ink.opacity(voice.isSpeaking ? 0.9 : 0.5)
    }
}
#endif
