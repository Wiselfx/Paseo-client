#if canImport(UIKit)
import PaseoStore
import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// M15: realtime voice wiring. The engine feeds the store (mic PCM + level), the store feeds the
/// engine (next chunks + stop signals). Capture start/stop is driven by the phase.
struct ComposerVoiceWiring: ViewModifier {
    let controller: ChatController?

    func body(content: Content) -> some View {
        if let controller {
            Wired(content: content, controller: controller)
        } else {
            content
        }
    }

    private struct Wired<C: View>: View {
        let content: C
        let controller: ChatController

        /// One line per voice-mode run, at the first chunk the daemon sends back.
        @State private var firstReplyLogged = false

        var body: some View {
            content
                .task {
                    // The composer can appear while the lane is already waiting; `.onChange`
                    // never fires for the initial value. The engine is built only when voice needs it.
                    if voice.isThinkingToneExpected {
                        bind()
                        controller.voiceEngine.startThinkingTone()
                    }
                    // Same reason: capture is started from the same place the callbacks are
                    // bound, so a composer opened on a live lane still records (D2 §4).
                    // DV28: a composer opened on a lane that is already up takes the wake lock
                    // too; the lane owns it from `.starting` to `.disabled`.
                    if voice.phase != .disabled { setKeepAwake(true) }
                    if voice.isVoiceMode { await startCapture() }
                }
                .onChange(of: voice.lastPlaybackError) { _, message in
                    guard let message else { return }
                    VoiceLog.log.error("playback: \(message, privacy: .public)")
                }
                .onChange(of: voice.error) { _, message in
                    guard let message else { return }
                    VoiceLog.log.error("lane: \(message, privacy: .public)")
                    // A lane that was up and then failed (a resync the daemon refused, a stop
                    // that errored) used to fail silently: the bar just disappeared. A start
                    // refusal is already toasted by `toggleVoiceMode`.
                    if voice.isVoiceMode || voice.phase != .disabled {
                        controller.showToast(message)
                    }
                }
                .onChange(of: voice.isSpeaking) { _, speaking in
                    VoiceLog.log.info("daemon VAD: speaking=\(speaking)")
                }
                .onChange(of: voice.isMuted) { _, muted in
                    // Muting clears the meter, like the store's own telemetry reset.
                    if muted {
                        controller.voiceEngineIfCreated?.meter.reset()
                        controller.voiceEngineIfCreated?.assistantMeter.reset()
                    }
                    // SPEC §15: one announcement per transition, never per frame.
                    if voice.isVoiceMode {
                        AccessibilityNotification.Announcement(
                            muted ? "Muted" : "Unmuted").post()
                    }
                }
                .onChange(of: voice.isAssistantAudioPlaying) { wasPlaying, playing in
                    // A stop clears playback too; that is not a hand-off to the user.
                    guard voice.isVoiceMode, voice.phase != .stopping else { return }
                    // The mix crosses 0.5 at the same point playback starts and ends, so the
                    // spoken hand-off matches the string's morph.
                    if playing, !wasPlaying {
                        AccessibilityNotification.Announcement("Assistant speaking").post()
                    } else if !playing, wasPlaying {
                        AccessibilityNotification.Announcement("Your turn").post()
                    }
                }
                .onChange(of: voice.phase) { previous, phase in
                    VoiceLog.log.info(
                        "lane phase: \(String(describing: phase), privacy: .public)")
                    // DV28: upstream holds one keep-awake tag (`paseo:voice`) from `startVoice`
                    // until `stopVoice`/`performLocalStop`, so the screen stays awake through
                    // `.starting`, `.waiting`, `.playing` and `.stopping` alike. Clearing it on
                    // every non-listening phase let auto-lock put the app in the background
                    // mid-turn, which ends voice.
                    setKeepAwake(phase != .disabled)
                    VoiceProbe.emit(.phase(
                        name: String(describing: phase),
                        at: Date.now.timeIntervalSince1970))
                    // SPEC §15: the exit is spoken once, when the lane actually leaves.
                    if phase == .disabled, previous == .stopping {
                        AccessibilityNotification.Announcement("Voice mode off").post()
                    }
                    switch VoicePhaseCapture.action(for: phase) {
                    // Capture is started once at `.listening` and kept live through waiting and
                    // playback (DV23): the daemon needs the mic for barge-in. Stopping it on a
                    // phase change tore down the reply and deactivated the session between
                    // every turn. Only the lane ending stops it.
                    case .start:
                        Task { await startCapture() }
                    case .stop:
                        controller.voiceEngineIfCreated?.stopCapture()
                    case .keep:
                        break
                    }
                }
                .onChange(of: voice.nextAudioChunk) { _, chunk in
                    guard let chunk else { return }
                    if !firstReplyLogged {
                        firstReplyLogged = true
                        VoiceLog.log.info(
                            "reply: first \(chunk.data.count)-byte chunk (\(chunk.format, privacy: .public))")
                    }
                    bind()
                    controller.voiceEngine.enqueue(chunk) { ok in
                        if ok {
                            voice.didPlayChunk(id: chunk.id)
                        } else {
                            voice.didFailChunk(id: chunk.id)
                        }
                    }
                }
                .onChange(of: voice.playbackStopRequested) { _, _ in
                    controller.voiceEngineIfCreated?.stopPlayback()
                }
                // M15: the thinking tone (upstream `reconcileCue`): only while the lane is waiting
                // for a reply and the daemon hears no speech. Timing lives in the engine.
                .onChange(of: voice.isThinkingToneExpected) { _, expected in
                    if expected {
                        bind()
                        controller.voiceEngine.startThinkingTone()
                    } else {
                        controller.voiceEngineIfCreated?.stopThinkingTone()
                    }
                }
                .onDisappear {
                    Task { await voice.stop() }
                    controller.voiceEngineIfCreated?.stopThinkingTone()
                    controller.voiceEngineIfCreated?.stopCapture()
                    setKeepAwake(false)
                }
        }

        /// SPEC §15: "Listening" once the string settles (the live ramp), and "Still connecting"
        /// once if a late mic holds the line for more than 3 s. Both are scheduled off the same
        /// event log the animation reads, so they cannot fire for a lane that has moved on.
        private func announceListening(readyAt: TimeInterval) {
            guard let startedAt = voice.composerKnot.startedAt else { return }
            let scale = voice.composerKnot.motionScale
            let settle = max(readyAt, startedAt + KnotTimeline.voiceLiveStart * scale)
            let delay = max(0, settle - Date.now.timeIntervalSince1970)
            Task { @MainActor [voice = voice] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled, voice.isVoiceMode, !voice.isMuted,
                    voice.composerKnot.startedAt == startedAt
                else { return }
                AccessibilityNotification.Announcement("Listening").post()
            }

            let holdLimit = startedAt + KnotTimeline.voiceIntroEnd * scale + 3.0
            guard readyAt > holdLimit else { return }
            let holdDelay = max(0, holdLimit - Date.now.timeIntervalSince1970)
            Task { @MainActor [voice = voice] in
                try? await Task.sleep(for: .seconds(holdDelay))
                guard !Task.isCancelled, voice.isVoiceMode,
                    voice.composerKnot.startedAt == startedAt,
                    Date.now.timeIntervalSince1970 < readyAt
                else { return }
                AccessibilityNotification.Announcement("Still connecting").post()
            }
        }

        private var voice: VoiceModeSession { controller.session.voiceSession }

        private func bind() {
            controller.voiceEngine.onCapturePCM = { data in
                voice.handleCapturePCM(data)
            }
            controller.voiceEngine.onVolumeLevel = { level in
                voice.handleCaptureVolume(level)
            }
            controller.voiceEngine.onInterruption = {
                // Upstream wires `onInterruption` to `runtime.stopVoice()`: a blocked interruption
                // (the system will not resume the session) ends voice mode. Muting the lane here
                // left a silent, unmutable lane up once the call ended — the old DV27 bug.
                Task { await voice.stop() }
            }
        }

        /// DV28: one wake lock for the whole lane, like upstream's `paseo:voice` keep-awake
        /// tag: raised when the session starts and lowered when it stops, never per phase.
        /// The guard keeps a phase change that doesn't move it off the UIKit property.
        private func setKeepAwake(_ on: Bool) {
            guard UIApplication.shared.isIdleTimerDisabled != on else { return }
            UIApplication.shared.isIdleTimerDisabled = on
        }

        private func startCapture() async {
            guard voice.isVoiceMode else { return }
            bind()
            do {
                // The lane can stop while a call suspends (the permission alert, the engine's
                // start): the phase handler has already stopped capture by then, and nothing
                // would stop what this resumes into. Check again after each suspension.
                try await controller.voiceEngine.requestMicPermission()
                guard voice.isVoiceMode, !Task.isCancelled else { return }
                try await controller.voiceEngine.startCapture()
                guard voice.isVoiceMode else {
                    controller.voiceEngine.stopCapture()
                    return
                }
                // `ready` is the end of the startup AEC window (≈2.0 s), inside the 3.86 s
                // intro. A lane that was already capturing has no future deadline: ready now.
                let warmupEnd = controller.voiceEngine.inputWarmupEndAt
                let readyAt = max(warmupEnd, Date.now.timeIntervalSince1970)
                voice.composerKnot.markReady(at: readyAt)
                announceListening(readyAt: readyAt)
            } catch {
                controller.showToast(error.localizedDescription)
                await voice.stop()
            }
        }
    }
}
#endif
