#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Upstream's dictation overlay (`dictation-controls.tsx`, `DictationOverlay`), monochrome: while
/// the mic is live the composer row becomes cancel · input meter · elapsed timer · insert ·
/// insert-and-send. After a stop on the daemon path the same row holds a spinner until the host's
/// final transcript lands (DV8), with cancel disabled the way upstream disables its actions while
/// processing. When the recording fails the overlay owns the row too (DV9): the field, Send and
/// the mic stay off screen, X discards and Retry replays or restarts. That reachability is what
/// keeps Retry and Discard from rewriting a draft the user has moved on from. It replaces the
/// field rather than sitting beside it, the way upstream swaps the whole input surface. Wording
/// is en.ts `message.dictation` (:362-371).
struct DictationOverlay: View {
    /// The live dictation. Passed whole, not as its `duration`: that ticks once a second, and
    /// only this overlay reads it, so only this overlay re-runs on the tick, not the composer.
    let dictation: DictationController
    let onCancel: () -> Void
    let onAccept: () -> Void
    let onAcceptAndSend: () -> Void
    let onRetry: () -> Void
    let onDiscard: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isFailed: Bool { dictation.failure != nil }

    var body: some View {
        HStack(spacing: ComposerMetrics.controlSpacing) {
            cancelButton

            if let failure = dictation.failure {
                // Upstream `message.dictation.failed`: "Dictation failed: {{error}}".
                Text("\(failure.title): \(failure.message)")
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.failureInk)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("composer.dictation.failed")
                actionButton(
                    "arrow.clockwise", label: "Retry dictation",
                    identifier: "composer.dictation.retry", action: onRetry)
            } else {
                // E1 §2.3: the meter takes every point the row does not need. A `Spacer` here
                // used to split that space with it (the meter got ~half the row); the bar count
                // comes from the width once at layout, never per frame.
                meter

                Text(formattedDuration)
                    .font(.paseo(.callout, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(Palette.ink)
                    .accessibilityIdentifier("composer.dictation.timer")

                // DV8: upstream's `actionsDisabled` branch — a spinner where insert and
                // insert-and-send were, because there is no transcript to insert yet.
                if dictation.isProcessing {
                    ProgressView()
                        .controlSize(.small)
                        .tint(Palette.ink)
                        .frame(
                            width: ComposerMetrics.controlSize * 2 + ComposerMetrics.controlSpacing,
                            height: ComposerMetrics.hitSize)
                        .accessibilityLabel("Transcribing dictation")
                        .accessibilityIdentifier("composer.dictation.processing")
                } else {
                    actionButton(
                        "pencil", label: "Insert transcription",
                        identifier: "composer.dictation.insert", action: onAccept)
                    actionButton(
                        "arrow.up", label: "Insert transcription and send",
                        identifier: "composer.dictation.insertAndSend",
                        // Enter confirms and sends while dictation is live (upstream
                        // `message-input-dictation-confirm-enter`). Safe because the overlay
                        // replaces the field: while it is up there is no text view for Return to
                        // insert a newline into.
                        shortcut: KeyboardShortcut(.return, modifiers: []),
                        action: onAcceptAndSend)
                }
            }
        }
        .frame(height: ComposerMetrics.hitSize)
        .padding(.horizontal, -ComposerMetrics.controlOverhang)
    }

    /// Upstream's `handleCancel`: X cancels a live recording but discards a failed one, so the
    /// failed row never offers two ways to abandon the same recording.
    private var cancelButton: some View {
        Button(action: isFailed ? onDiscard : onCancel) {
            Image(systemName: "xmark")
                .font(.glyph(.regular, weight: .medium))
                .frame(width: ComposerMetrics.controlSize, height: ComposerMetrics.controlSize)
                .composerControlProbe("composer.dictation.cancel.visual")
                .foregroundStyle(Palette.ink)
                .background(Palette.chip, in: .circle)
                .frame(width: ComposerMetrics.hitSize, height: ComposerMetrics.hitSize)
                .contentShape(.rect)
                .composerControlProbe("composer.dictation.cancel.hit")
        }
        .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
        .disabled(dictation.isProcessing)
        .opacity(dictation.isProcessing ? 0.5 : 1)
        .accessibilityLabel(isFailed ? "Discard dictation" : "Cancel dictation")
        .accessibilityIdentifier(
            isFailed ? "composer.dictation.discard" : "composer.dictation.cancel")
    }

    /// The live level, the same waveform the voice bar draws (D2 §4), filling the row (E1 §2.3).
    private var meter: some View {
        LiveWaveform(
            buffer: dictation.waveform, isActive: true,
            barWidth: ComposerMetrics.waveformBarWidth, barGap: ComposerMetrics.waveformBarGap,
            maxBarHeight: ComposerMetrics.waveformHeight)
    }

    private func actionButton(
        _ symbol: String, label: String, identifier: String,
        shortcut: KeyboardShortcut? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.glyph(.regular, weight: .semibold))
                .frame(width: ComposerMetrics.controlSize, height: ComposerMetrics.controlSize)
                .composerControlProbe("\(identifier).visual")
                .foregroundStyle(Palette.background)
                .background(Palette.ink, in: .circle)
                .frame(width: ComposerMetrics.hitSize, height: ComposerMetrics.hitSize)
                .contentShape(.rect)
                .composerControlProbe("\(identifier).hit")
        }
        .buttonStyle(ComposerPressStyle(reduceMotion: reduceMotion))
        .keyboardShortcut(shortcut)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
    }

    /// Upstream `formatDuration`: zero-padded minutes and seconds.
    private var formattedDuration: String {
        let total = max(0, Int(dictation.duration))
        return Duration.seconds(total).formatted(.time(pattern: .minuteSecond(padMinuteToLength: 2)))
    }
}
#endif
