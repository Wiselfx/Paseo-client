#if canImport(UIKit)
import AVFoundation
import Foundation
import OSLog
import PaseoStore

/// M15: realtime voice audio engine: records via `AVAudioEngine` + `.voiceChat`, converts
/// taps to 16 kHz 16-bit mono PCM (`audio/pcm;rate=16000;bits=16`) for `VoiceModeSession`,
/// and plays daemon `audio_output` chunks (PCM16 at the wire rate, or mp3) through a queued
/// player node, calling back when each chunk finishes so the store can ack it.
///
/// Mic permission reuses the dictation flow (asked on first use, same prompt).
/// Apple-only; parse-checked only, so every call here needs an Xcode pass.
@MainActor
final class VoiceAudioEngine {
    /// Fired per converted mic chunk, in capture order.
    var onCapturePCM: (Data) -> Void = { _ in }
    /// Fired per input buffer with the eased 0…1 mic level; the store smooths/publishes it.
    var onVolumeLevel: (Double) -> Void = { _ in }
    /// Fired when an interruption means the lane cannot continue: the OS will not resume the
    /// audio session (upstream's "blocked" event), so the caller ends voice mode. A resumable
    /// interruption pauses and resumes capture in place instead.
    var onInterruption: () -> Void = {}

    /// Voice mode's levels (D2 §4): the composer's knot reads it, and the store's 0…1 telemetry
    /// is fed from the same eased value, so the meter and the accessibility percentage agree.
    let waveform: LiveWaveformBuffer
    /// Maps and eases every captured buffer on the capture queue, straight into `waveform`.
    let meter: AudioLevelMeter
    /// The assistant's playback levels, stamped with each window's play time: the knot morphs
    /// between the user's voice and the reply instead of popping between modes.
    let assistantWaveform: LiveWaveformBuffer
    let assistantMeter: AudioLevelMeter
    /// When the startup AEC discard ends (seconds since 1970), or 0 if capture is not running.
    private(set) var inputWarmupEndAt: TimeInterval = 0

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    /// The thinking tone gets its own node: it must never sit in the TTS queue or touch a
    /// chunk's `audio_played` ack.
    private let cuePlayer = AVAudioPlayerNode()
    private var cueTask: Task<Void, Never>?
    private var isCapturing = false
    /// The system has suspended the audio session (`.began`). Capture and playback are paused,
    /// but the engine must not be restarted from any other path: `engine.start()` implicitly
    /// re-activates the session, so a route change or a queued chunk would silently take the
    /// session back mid-call (upstream `checkEngineIsRunning` is gated on `isSessionActive`).
    /// Cleared by `.ended` and when capture stops; `.ended` + `.shouldResume` is the resume path.
    private var isInterrupted = false
    /// Between the tap on the primary and `engine.start()` returning. A second start must not
    /// install a second tap (AVFoundation raises on that, it does not stack).
    private var isStarting = false
    /// The input tap is installed, so removing it is safe (removing a tap that was never
    /// installed raises).
    private var tapInstalled = false
    /// Bumped by every stop; a start that is still awaiting the session compares it after each
    /// await and tears its own half-built capture down instead of going live.
    private var captureGeneration = 0
    /// `setVoiceProcessingEnabled` is a one-way, expensive graph change: remember it.
    private var voiceProcessingEnabled = false
    private var playerAttached = false
    private var hasLoggedPlaybackStart = false
    /// Two AEC windows per capture session: the startup one (armed at capture start, so it ends
    /// inside the voice intro) and the reply one (armed at the first PCM playback, when VPIO
    /// finally has the assistant's voice to converge on). Separate flags because the startup arm
    /// must not consume the reply arm.
    private var hasArmedStartupWarmup = false
    private var hasArmedReplyWarmup = false
    private var interruptionObservers: [NSObjectProtocol] = []
    private var playbackQueue: [QueuedChunk] = []
    private var isPlayingNow = false
    private var nextNodeID = 0
    /// After the reply ends naturally with nothing queued, feeds the assistant ring zero-RMS
    /// windows so the composer's spring releases to idle instead of holding the last syllable.
    private var assistantSilenceTask: Task<Void, Never>?
    /// The chunk the player is rendering. The schedule completion is `@Sendable`, so it
    /// captures the node id only and reads the completion back here on the main actor.
    private var inFlight: (nodeID: Int, completion: (Bool) -> Void)?
    /// The previous `setActive(false)`, awaited before the next activation so an old teardown
    /// can never land on a session we just turned on.
    private var pendingDeactivation: Task<Void, Never>?
    private let playbackConverter = VoiceFormatConverter()

    /// Everything the player node plays is converted into this one format, and the node is
    /// connected with it. `scheduleBuffer` neither resamples nor remixes: a buffer whose
    /// sample rate or channel count differs from the node's output bus plays at the wrong
    /// speed or fails to schedule, so "connect with nil and let the engine convert" is not
    /// a thing. Mono float32 at the daemon's TTS rate.
    private let playbackFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false)

    private struct QueuedChunk {
        var id: String
        var data: Data
        var format: String
        var completion: (Bool) -> Void
    }

    init() {
        let buffer = LiveWaveformBuffer()
        waveform = buffer
        meter = AudioLevelMeter(band: .voiceChat, buffer: buffer)
        let assistant = LiveWaveformBuffer()
        assistantWaveform = assistant
        assistantMeter = AudioLevelMeter(band: .voiceChat, buffer: assistant)
    }

    /// Capture DSP runs off the main actor: the tap only copies samples, the pipeline converts
    /// them, maps the level into the ring, and reports the chunk on the main actor at most 30
    /// times a second (H1 §3).
    private lazy var capturePipeline = VoiceCapturePipeline(meter: meter) {
        [weak self] level, pcm in
        Task { @MainActor in
            guard let self else { return }
            if !pcm.isEmpty { self.onCapturePCM(pcm) }
            self.onVolumeLevel(level)
        }
    }

    // MARK: Permissions + session

    /// Throws unless mic recording was granted (asks first, like dictation).
    func requestMicPermission() async throws {
        // AVAudioApplication (iOS 17+) replaces the deprecated AVAudioSession permission API.
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            return
        case .undetermined:
            if await AVAudioApplication.requestRecordPermission() { return }
            throw Self.micDenied
        case .denied:
            throw Self.micDenied
        @unknown default:
            return
        }
    }

    private static var micDenied: NSError {
        NSError(
            domain: "paseo.voice", code: 1,
            userInfo: [NSLocalizedDescriptionKey: "Microphone permission is required to capture audio. Please enable microphone access in system settings."])
    }

    private func activateSession() async throws {
        await pendingDeactivation?.value
        pendingDeactivation = nil
        try await Self.activateSessionOffMain()
    }

    private func deactivateSession() {
        pendingDeactivation = Task { await Self.deactivateSessionOffMain() }
    }

    // MARK: Off-main session calls
    //
    // `setCategory`/`setActive` wait on the audio server; on the main actor that is an Xcode
    // hang-risk fault. Nonisolated statics put the calls on the cooperative pool.

    nonisolated private static func activateSessionOffMain() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord, mode: .voiceChat,
            options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP])
        // Upstream asks for 16 kHz (`AudioEngine.setupAudioSession`), the rate the daemon reads.
        // The hardware may ignore it; the capture converter handles whatever it gives us.
        try? session.setPreferredSampleRate(16_000)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    nonisolated private static func deactivateSessionOffMain() async {
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        // `.voiceChat` must not outlive the voice session: it is a `.playAndRecord` category, so
        // every later sound the app makes would go through the voice-processing chain (and the
        // receiver) instead of the normal route. Same reason as `DictationController`.
        try? session.setCategory(.ambient, options: [.mixWithOthers])
    }

    // MARK: Graph

    /// The session is shared by capture and playback; the player is attached and connected
    /// exactly once, with `playbackFormat`. The `!isRunning` check in
    /// `ensureEngineRunning()` is what makes playback happen at all — scheduling into a
    /// stopped engine never plays.
    private func connectPlaybackGraph() -> Bool {
        if playerAttached { return true }
        guard let format = playbackFormat else { return false }
        engine.attach(player)
        engine.attach(cuePlayer)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.connect(cuePlayer, to: engine.mainMixerNode, format: format)
        playerAttached = true
        return true
    }

    /// The graph, without starting it: the playback nodes, then the input node's voice
    /// processing. Order matters — enabling voice processing reconfigures the input node, so the
    /// tap must be installed (with the node's *current* output format) afterwards.
    private func prepareGraph() throws {
        guard connectPlaybackGraph() else {
            throw Self.engineError("Voice playback is unavailable on this device.")
        }
        enableVoiceProcessing()
    }

    /// `setVoiceProcessingEnabled` reconfigures the IO unit's hardware chain and is the longest
    /// block in this file (Xcode flags it as a main-actor hang risk). It only ever runs on a
    /// stopped engine, before the tap exists, so nothing else touches the graph while it runs;
    /// `stopCapture` during a start only bumps the generation and lets the start unwind itself.
    /// The playback path (`prepareGraph`) keeps the main-actor variant: by the time audio plays,
    /// capture has already latched it.
    private func enableVoiceProcessingOffMain() async {
        guard !voiceProcessingEnabled else { return }
        let box = VoiceInputNodeBox(node: engine.inputNode)
        do {
            try await Self.reconfigureInputOffMain(box)
            voiceProcessingEnabled = true
            // Upstream mutes the voice-processing input whenever it is not recording, so a lane
            // that only plays audio never holds the mic open.
            setVoiceProcessingInputMuted(true)
            VoiceLog.log.info("capture: voice processing (AEC) enabled")
        } catch {
            let nsError = error as NSError
            VoiceLog.log.error(
                "capture: voice processing unavailable, continuing without AEC — \(nsError.domain, privacy: .public) \(nsError.code)")
        }
    }

    /// `@concurrent`: the blocking reconfigure runs off the main actor, stated once here. The input
    /// node travels in `VoiceInputNodeBox` (see that type for why it is `Sendable`).
    @concurrent nonisolated private static func reconfigureInputOffMain(_ box: VoiceInputNodeBox) async throws {
        try box.node.setVoiceProcessingEnabled(true)
    }

    /// Echo cancellation (E1 §3.3). Without it the speaker's audio comes back through the mic:
    /// the daemon's VAD hears "speech" the whole time a reply plays, `voice_input_state` stops
    /// playback on every chunk, and the transcriber hears the assistant instead of the user.
    /// Upstream enables it on the input node (`expo-two-way-audio` `AudioEngine.setup`).
    private func enableVoiceProcessing() {
        guard !voiceProcessingEnabled else { return }
        do {
            try engine.inputNode.setVoiceProcessingEnabled(true)
            voiceProcessingEnabled = true
            // Upstream mutes the voice-processing input whenever it is not recording
            // (`AudioEngine.setup`), so a lane that only plays audio never holds the mic open.
            setVoiceProcessingInputMuted(true)
            VoiceLog.log.info("capture: voice processing (AEC) enabled")
        } catch {
            let nsError = error as NSError
            VoiceLog.log.error(
                "capture: voice processing unavailable, continuing without AEC — \(nsError.domain, privacy: .public) \(nsError.code)")
        }
    }

    /// The mic is only open while we record. Playback (a reply, the thinking tone) keeps the
    /// engine running with the input muted, like upstream's `isVoiceProcessingInputMuted`.
    private func setVoiceProcessingInputMuted(_ muted: Bool) {
        guard voiceProcessingEnabled else { return }
        engine.inputNode.isVoiceProcessingInputMuted = muted
    }

    private func ensureEngineRunning() throws {
        // Never start the engine while the system has interrupted us: `engine.start()`
        // implicitly re-activates the session, which would silently take it back mid-call.
        // Playback paths treat this like any other engine failure (ack the chunk, drop the cue).
        guard !isInterrupted else {
            throw Self.engineError("The audio session is interrupted.")
        }
        try prepareGraph()
        if !engine.isRunning {
            engine.prepare()
            try engine.start()
        }
    }

    private static func engineError(_ message: String) -> NSError {
        NSError(
            domain: "paseo.voice", code: 3,
            userInfo: [NSLocalizedDescriptionKey: message])
    }

    // MARK: Capture

    func startCapture() async throws {
        guard !isCapturing, !isStarting else { return }
        VoiceProbe.emit(.captureStart(at: Date.now.timeIntervalSince1970))
        isStarting = true
        // A stale `.began` task queued just before the last stop must not keep this new lane
        // permanently "interrupted"; the system interruption state belongs to the old capture.
        isInterrupted = false
        captureGeneration += 1
        let generation = captureGeneration
        VoiceLog.log.info("capture: start")
        do {
            try await activateSession()
            guard generation == captureGeneration else {
                // Stopped while the session was coming up: give it straight back.
                pendingDeactivation = Task { await Self.deactivateSessionOffMain() }
                isStarting = false
                return
            }
            VoiceLog.log.info("capture: session active (.playAndRecord/.voiceChat)")
            guard connectPlaybackGraph() else {
                throw Self.engineError("Voice playback is unavailable on this device.")
            }
            // The blocking half of `prepareGraph`, off the main actor: it changes the input
            // format, so it must finish before the tap's format is read.
            await enableVoiceProcessingOffMain()
            guard generation == captureGeneration else {
                // Stopped while the graph was being prepared: the session is already active,
                // so hand it back instead of leaving the mic open on a dead engine.
                isStarting = false
                pendingDeactivation = Task { await Self.deactivateSessionOffMain() }
                return
            }
            // A new session gets its own warm-up window: VPIO's canceller re-converges every
            // time capture starts, and a deadline left over from the last session must not drop
            // this one's first audio. Queued before the tap can deliver anything (E1b).
            hasArmedStartupWarmup = false
            hasArmedReplyWarmup = false
            inputWarmupEndAt = 0
            capturePipeline.resetWarmupWindow()
            // The 2.0 s discard starts with the lane, not with the first reply, so it finishes
            // ≈2.0 s into the 3.86 s voice intro and the string can breathe at the hand-off.
            armStartupWarmup()
            installInputTap()
            try engine.start()
            guard generation == captureGeneration else {
                // The user stopped during `engine.start()`. This engine is ours to release.
                removeInputTap()
                engine.stop()
                isStarting = false
                pendingDeactivation = Task { await Self.deactivateSessionOffMain() }
                return
            }
            setVoiceProcessingInputMuted(false)
            VoiceLog.log.info("capture: engine started")
        } catch {
            let nsError = error as NSError
            VoiceLog.log.error(
                "capture: start failed — \(nsError.domain, privacy: .public) \(nsError.code): \(nsError.localizedDescription, privacy: .public)")
            // The tap must not survive a failed start: the next start would throw on a reused
            // tap (and record during a dead engine). `tapInstalled` keeps this from removing a
            // tap that was never installed, which raises inside AVFoundation.
            removeInputTap()
            engine.stop()
            isStarting = false
            // A start that failed after activation used to leave `.playAndRecord` active with
            // nothing recording: the mic indicator stayed lit and later audio stayed ducked.
            pendingDeactivation = Task { await Self.deactivateSessionOffMain() }
            throw error
        }
        isStarting = false
        isCapturing = true
        VoiceProbe.emit(.captureLive(at: Date.now.timeIntervalSince1970))
        MicrophoneSessionOwner.voiceCaptureActive = true
        observeAudioEvents()
    }

    func stopCapture() {
        guard isCapturing || isStarting || tapInstalled else { return }
        captureGeneration += 1
        isStarting = false
        isInterrupted = false
        guard isCapturing else {
            // A stop that lands during `.starting`: `startCapture` sees the generation change
            // and releases what it built. Nothing else to do here.
            return
        }
        isCapturing = false
        VoiceLog.log.info("capture: stop")
        VoiceProbe.emit(.captureStop(at: Date.now.timeIntervalSince1970))
        setVoiceProcessingInputMuted(true)
        meter.reset()
        assistantMeter.reset()
        inputWarmupEndAt = 0
        removeInputTap()
        engine.stop()
        MicrophoneSessionOwner.voiceCaptureActive = false
        // Capture ending takes playback with it: `engine.stop()` fires the in-flight
        // schedule completion, and that must not restart the engine on a session we are
        // about to deactivate.
        stopPlayback()
        removeInterruptionObservers()
        // Voice has ended: release the session even if playback was active — otherwise
        // the `.playAndRecord` session (and the user's background music) stay hijacked.
        deactivateSession()
    }

    /// Removes the input tap only when one is installed (removing a tap that was never installed
    /// raises inside AVFoundation), and only once.
    private func removeInputTap() {
        guard tapInstalled else { return }
        tapInstalled = false
        engine.inputNode.removeTap(onBus: 0)
    }

    /// The tap block only copies: the buffer is reused by the engine as soon as the block
    /// returns, and all conversion happens on the pipeline's own queue.
    private func installInputTap() {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let pipeline = capturePipeline
        // Explicitly @Sendable: a closure formed in this @MainActor class would otherwise be
        // main-actor isolated, and Swift 6's runtime check traps when the audio thread calls it.
        input.installTap(onBus: 0, bufferSize: 4096, format: format) { @Sendable buffer, _ in
            pipeline.capture(buffer)
        }
        tapInstalled = true
    }

    /// Route change: the input device or its format may have changed, so the old tap would
    /// deliver silence or a format the converter can't use. Reinstall it and bring capture back,
    /// like upstream's configuration-change restart (`checkEngineIsRunning`).
    private func reinstallTapForRouteChange() {
        // An interruption (a call) owns the session right now. Restarting the engine here would
        // re-take it and unmute the mic mid-call; `.ended` + `.shouldResume` resumes instead.
        guard isCapturing, !isInterrupted else { return }
        VoiceLog.log.info("capture: route changed, reinstalling the tap")
        removeInputTap()
        engine.stop()
        do {
            try prepareGraph()
            installInputTap()
            try engine.start()
            // A route change during a paused lane (e.g. the tail of an interruption) must not
            // leave the voice-processing input muted once capture is running again.
            setVoiceProcessingInputMuted(false)
        } catch {
            // A failed restart leaves capture dead; the user sees the mic not working
            // and can stop/start voice mode, which rebuilds the whole session.
            let nsError = error as NSError
            VoiceLog.log.error(
                "capture: tap reinstall failed — \(nsError.domain, privacy: .public) \(nsError.code)")
        }
    }

    /// Upstream `handleAudioSessionInterruption` (`expo-two-way-audio/ios/AudioEngine.swift`):
    /// `.began` pauses recording and playback but keeps the lane up, and the JS runtime is told
    /// only when the session will not come back (`.ended` without `.shouldResume`, which the
    /// native module reports as "blocked"). Mirror that: pause the mic and player here, resume
    /// them on `.shouldResume`, and end voice mode only when the system refuses to resume.
    private func handleInterruption(
        type: AVAudioSession.InterruptionType, options: AVAudioSession.InterruptionOptions
    ) {
        switch type {
        case .began:
            VoiceLog.log.info("interruption: began, capture paused and playback stopped")
            isInterrupted = true
            stopPlayback()
            // Upstream `toggleRecording(false)`: the lane stays up, the mic stops feeding.
            setVoiceProcessingInputMuted(true)
        case .ended:
            isInterrupted = false
            // Only resume when the system says so (call ended and media was playing).
            if options.contains(.shouldResume) {
                VoiceLog.log.info("interruption: ended with shouldResume, resuming the lane")
                // The lane can be stopped while the interruption is up. Reactivating the
                // session in that case would leave `.playAndRecord` active with no capture.
                guard isCapturing else { return }
                Task { [weak self] in
                    guard let self else { return }
                    do {
                        try await self.activateSession()
                    } catch {
                        // Starting the engine would silently re-take a session we could not
                        // activate, so treat this like a blocked interruption and end the lane.
                        VoiceLog.log.error("interruption: session did not reactivate, ending voice mode")
                        self.onInterruption()
                        return
                    }
                    guard self.isCapturing else {
                        // `stopCapture()` ran while the session was reactivating: hand the
                        // session straight back instead of leaving it active with no capture.
                        self.deactivateSession()
                        return
                    }
                    self.resumeCaptureAfterInterruption()
                }
            } else {
                // Upstream reports this as "blocked": the system will not resume the session, so
                // the client ends voice mode instead of leaving a dead lane on screen.
                VoiceLog.log.info("interruption: ended without shouldResume, ending voice mode")
                onInterruption()
            }
        @unknown default:
            break
        }
    }

    /// Brings capture back after a resumable interruption. The tap and graph are intact (the
    /// system only suspended the engine), so this restarts the engine and unmutes the
    /// voice-processing input; a failed restart means the session never came back and the lane
    /// should end rather than sit there muted.
    private func resumeCaptureAfterInterruption() {
        do {
            try ensureEngineRunning()
        } catch {
            let nsError = error as NSError
            VoiceLog.log.error(
                "interruption: capture did not resume — \(nsError.domain, privacy: .public) \(nsError.code)")
            onInterruption()
            return
        }
        setVoiceProcessingInputMuted(false)
        VoiceLog.log.info("interruption: capture resumed")
    }

    private func observeAudioEvents() {
        guard interruptionObservers.isEmpty else { return }
        let center = NotificationCenter.default
        interruptionObservers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let optionsRaw = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor in
                guard let self else { return }
                switch raw {
                case AVAudioSession.InterruptionType.began.rawValue:
                    self.handleInterruption(type: .began, options: [])
                case AVAudioSession.InterruptionType.ended.rawValue:
                    self.handleInterruption(
                        type: .ended,
                        options: AVAudioSession.InterruptionOptions(rawValue: optionsRaw))
                default:
                    break
                }
            }
        })
        interruptionObservers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { [weak self] _ in
            Task { @MainActor in
                self?.reinstallTapForRouteChange()
            }
        })
    }

    private func removeInterruptionObservers() {
        for observer in interruptionObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        interruptionObservers = []
    }

    // MARK: Playback (store drives order; engine just plays)

    /// Enqueues one chunk; `completion(true)` fires when it finished playing,
    /// `completion(false)` when it was dropped (stop/overflow in the store).
    func enqueue(_ chunk: VoiceModeSession.AudioPlaybackChunk, completion: @escaping (Bool) -> Void) {
        VoiceLog.log.debug(
            "playback: chunk \(chunk.id, privacy: .public) \(chunk.data.count) bytes \(chunk.format, privacy: .public)")
        playbackQueue.append(QueuedChunk(
            id: chunk.id, data: chunk.data, format: chunk.format, completion: completion))
        drainQueue()
    }

    /// Stops the in-flight chunk and drops the queue (interrupt / stop voice mode).
    func stopPlayback() {
        // The thinking tone is part of "playback" for interrupt/stop purposes: upstream
        // stops the cue on an interrupt, on server speech and on every local stop.
        stopThinkingTone()
        // Invalidate the in-flight completion: `player.stop()` fires it, and it must not
        // ack a chunk that was cut off or start the next one.
        nextNodeID += 1
        inFlight = nil
        for item in playbackQueue { item.completion(false) }
        playbackQueue = []
        player.stop()
        isPlayingNow = false
        hasLoggedPlaybackStart = false
        assistantSilenceTask?.cancel()
        assistantSilenceTask = nil
        assistantMeter.reset()
    }

    /// Walks a decoded chunk in ~1/30 s windows, maps each RMS like the mic and stamps it with
    /// the window's play time. `AudioLevelMeter` applies the same 0.6/0.15 easing, so the knot's
    /// spring reads an already-calm, 30 Hz signal.
    private func pushAssistantLevels(from buffer: AVAudioPCMBuffer) {
        // A new chunk owns the ring again: drop any pending silence tail.
        assistantSilenceTask?.cancel()
        assistantSilenceTask = nil
        guard buffer.frameLength > 0, let samples = buffer.floatChannelData?[0] else { return }
        let rate = buffer.format.sampleRate
        let windowLength = max(1, Int(rate / 30))
        let total = Int(buffer.frameLength)
        let start = Date.now.timeIntervalSince1970
        var index = 0
        while index < total {
            let count = min(windowLength, total - index)
            var sum: Float = 0
            for sample in 0..<count {
                let value = samples[index + sample]
                sum += value * value
            }
            let rms = (sum / Float(count)).squareRoot()
            assistantMeter.push(
                rms: rms, at: start + Double(index) / rate)
            index += count
        }
    }

    private func drainQueue() {
        guard !isPlayingNow, let next = playbackQueue.first else { return }
        do {
            try ensureEngineRunning()
        } catch {
            let nsError = error as NSError
            VoiceLog.log.error(
                "playback: engine unavailable — \(nsError.domain, privacy: .public) \(nsError.code): \(nsError.localizedDescription, privacy: .public)")
            // Ack it failed and drop it: leaving it at the head would replay stale speech once
            // the engine comes back (notably after an interruption resume) and ack it twice.
            playbackQueue.removeFirst()
            next.completion(false)
            return
        }
        playbackQueue.removeFirst()
        guard let buffer = playbackBuffer(data: next.data, format: next.format) else {
            VoiceLog.log.error(
                "playback: cannot decode \(next.format, privacy: .public), chunk dropped")
            next.completion(false)
            drainQueue()
            return
        }
        if !hasLoggedPlaybackStart {
            hasLoggedPlaybackStart = true
            VoiceLog.log.info(
                "playback: start \(next.format, privacy: .public), \(next.data.count) bytes")
        }
        pushAssistantLevels(from: buffer)
        armInputWarmupIfNeeded()
        isPlayingNow = true
        nextNodeID += 1
        let nodeID = nextNodeID
        inFlight = (nodeID, next.completion)
        player.scheduleBuffer(
            buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack
        ) { @Sendable [weak self] _ in
            Task { @MainActor in
                guard let self, nodeID == self.nextNodeID,
                    let finished = self.inFlight, finished.nodeID == nodeID
                else { return }
                self.inFlight = nil
                self.isPlayingNow = false
                finished.completion(true)
                self.drainQueue()
                // The reply ended with no chunk behind it: release the assistant level so the
                // knot returns to idle instead of breathing the last syllable's amplitude.
                if !self.isPlayingNow, self.playbackQueue.isEmpty {
                    self.scheduleAssistantSilence()
                }
            }
        }
        player.play()
    }

    /// Eases the assistant ring to zero over ~0.65 s after a natural end. Cancelled the moment
    /// another chunk is scheduled, so a reply's pauses never read as silence between words.
    private func scheduleAssistantSilence() {
        assistantSilenceTask?.cancel()
        assistantSilenceTask = Task { @MainActor [weak self] in
            for _ in 0..<20 {
                try? await Task.sleep(for: .milliseconds(33))
                guard let self, !Task.isCancelled else { return }
                self.assistantMeter.push(rms: 0, at: Date.now.timeIntervalSince1970)
            }
            self?.assistantSilenceTask = nil
        }
    }

    /// Upstream arms the AEC warm-up in `playPCMData`
    /// (`expo-two-way-audio/ios/AudioEngine.swift:248-253`): the first PCM playback drops the
    /// next two seconds of mic (`discardFirstInputMillis`, `:30`) so AEC can adapt.
    /// Dropped audio is not processed at all — no level, nothing sent (`:175-179`).
    ///
    /// Armed once per capture session, on the first reply chunk. Capture now stays live across
    /// `.waiting` and `.playing`, so this is one window at the start of the lane, not a fresh
    /// hole between turns. The thinking cue deliberately does not arm it: the cue plays while
    /// the user is most likely to barge in, and dropping those two seconds would mute the
    /// barge-in. Only armable while the mic is live — a chunk scheduled while capture is
    /// stopped must not consume the window.
    private func armInputWarmupIfNeeded() {
        guard isCapturing, !hasArmedReplyWarmup else { return }
        hasArmedReplyWarmup = true
        VoiceLog.log.info(
            "capture: AEC warm-up window armed by the first reply — dropping mic for \(VoiceCapturePipeline.warmupDiscardSeconds) s")
        capturePipeline.discardInput(
            until: Date.now.timeIntervalSince1970 + VoiceCapturePipeline.warmupDiscardSeconds,
            source: "reply")
    }

    /// Arms the startup window and remembers when it ends: the wiring marks the composer knot
    /// ready at that instant, so `ready ≈ 2.0 s` and the normal intro path runs.
    private func armStartupWarmup() {
        guard !hasArmedStartupWarmup else { return }
        hasArmedStartupWarmup = true
        let deadline = Date.now.timeIntervalSince1970 + VoiceCapturePipeline.warmupDiscardSeconds
        inputWarmupEndAt = deadline
        VoiceLog.log.info(
            "capture: startup AEC warm-up armed — dropping mic for \(VoiceCapturePipeline.warmupDiscardSeconds) s")
        capturePipeline.discardInput(
            until: deadline, source: "startup")
    }

    /// Settings → Diagnostics "Test audio". Upstream plays the thinking-tone blob here
    /// (`handlePlaybackTest` in `settings-screen.tsx`), so this is the same asset and the
    /// same format, once. Always returns: starts and connects the engine, and a timeout
    /// just past the tone's length releases the caller even if the render completion
    /// never fires (stopped/unconnected engine).
    func playTestTone() async throws {
        guard let tone = thinkingTone else {
            throw Self.engineError("Could not load the audio test tone.")
        }
        // Upstream stops the engine before the test tone; do the same so it never queues
        // behind TTS chunks or the cue.
        stopPlayback()
        try ensureEngineRunning()
        let finished = PlaybackCompletion()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            finished.attach(cont)
            Task { try? await Task.sleep(for: .milliseconds(Int(tone.durationMs.rounded()) + 1_000)); finished.finish() }
            player.scheduleBuffer(
                tone.buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack
            ) { @Sendable _ in
                finished.finish()
            }
            player.play()
        }
    }

    // MARK: Thinking tone

    /// Upstream `THINKING_TONE_MIN_SILENCE_MS`: a reply is spoken one TTS segment per
    /// sentence, and those gaps are short; the cue is for a wait the user can't otherwise
    /// explain, so it only starts once the silence has outlasted them.
    private static let thinkingToneMinSilenceMs = 1_500
    /// Upstream `THINKING_TONE_REPEAT_GAP_MS`.
    private static let thinkingToneRepeatGapMs = 350
    /// Upstream's `audio/pcm;rate=16000;bits=16` cue asset.
    private static let thinkingToneSampleRate = 16_000.0

    private struct ThinkingTone {
        var buffer: AVAudioPCMBuffer
        var durationMs: Double
    }

    /// Upstream's `thinking-tone.native-pcm.ts` blob verbatim (16 kHz mono PCM16, 2.98 s,
    /// already attenuated to ≈ -22 dBFS — do not re-gain it), converted once into
    /// `playbackFormat`. Bundled as `Resources/thinking-tone.pcm`.
    private lazy var thinkingTone: ThinkingTone? = {
        guard let format = playbackFormat,
            let url = Bundle.module.url(forResource: "thinking-tone", withExtension: "pcm"),
            let data = try? Data(contentsOf: url),
            let sourceFormat = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: Self.thinkingToneSampleRate,
                channels: 1, interleaved: true),
            let source = Self.pcm16Buffer(data: data, format: sourceFormat),
            let buffer = playbackConverter.convert(source, to: format)
        else { return nil }
        return ThinkingTone(
            buffer: buffer,
            durationMs: Double(data.count / 2) / Self.thinkingToneSampleRate * 1000)
    }()

    /// Starts the looping thinking tone (`reconcileCue` upstream): first tone after 1.5 s,
    /// then `duration + 350 ms` after each tone has finished playing. Idempotent while it
    /// is already running. The caller drives this from `VoiceModeSession.isThinkingToneExpected`.
    func startThinkingTone() {
        guard cueTask == nil, thinkingTone != nil else { return }
        cueTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(Self.thinkingToneMinSilenceMs))
                while true {
                    await self.playThinkingToneOnce()
                    guard let tone = self.thinkingTone else { return }
                    try await Task.sleep(
                        for: .milliseconds(
                            Int((tone.durationMs + Double(Self.thinkingToneRepeatGapMs)).rounded())))
                }
            } catch {
                // Cancelled by `stopThinkingTone()`, which also stopped the cue player.
            }
        }
    }

    /// Stops it now: the reply started, the phase left `.waiting`, the user spoke, voice
    /// stopped or the connection went away.
    func stopThinkingTone() {
        cueTask?.cancel()
        cueTask = nil
        cuePlayer.stop()
    }

    /// One pass of the tone on the cue node, resolved when it finishes rendering (or the
    /// node is stopped by `stopThinkingTone()`).
    private func playThinkingToneOnce() async {
        guard let tone = thinkingTone else { return }
        guard (try? ensureEngineRunning()) != nil else { return }
        // The cue does not arm the AEC window: it is quiet, and the user may barge in over it.
        let finished = PlaybackCompletion()
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            finished.attach(cont)
            cuePlayer.scheduleBuffer(
                tone.buffer, at: nil, options: [], completionCallbackType: .dataPlayedBack
            ) { @Sendable _ in
                finished.finish()
            }
            cuePlayer.play()
        }
    }

    // MARK: Decoding

    /// One daemon chunk in `playbackFormat`: `pcm` chunks are widened and rate-converted,
    /// mp3/wav are decoded and converted. Nil means "cannot play" (the store acks it
    /// through the failure path, exactly like a malformed base64 payload).
    private func playbackBuffer(data: Data, format: String) -> AVAudioPCMBuffer? {
        guard let output = playbackFormat else { return nil }
        let source = Self.describe(format)
        if source.isPCM {
            guard source.bits == 16 else { return nil }
            guard let sourceFormat = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: source.sampleRate, channels: 1,
                interleaved: true),
                let buffer = Self.pcm16Buffer(data: data, format: sourceFormat)
            else { return nil }
            return playbackConverter.convert(buffer, to: output)
        }
        guard let decoded = Self.decodedFileBuffer(data: data, suffix: source.container) else {
            return nil
        }
        return playbackConverter.convert(decoded, to: output)
    }

    /// The wire format strings look like `audio/pcm;rate=24000;bits=16`, `pcm;rate=24000`
    /// or `audio/mpeg`. The rate is parsed, not assumed: a chunk's rate is whatever the
    /// daemon's TTS produced.
    private struct SourceFormat {
        var isPCM: Bool
        var sampleRate: Double
        var bits: Int
        var container: String
    }

    private static func describe(_ format: String) -> SourceFormat {
        let lower = format.lowercased()
        var sampleRate = 24_000.0
        var bits = 16
        for part in lower.split(whereSeparator: { $0 == ";" || $0 == "," }) {
            let piece = part.trimmingCharacters(in: .whitespaces)
            if piece.hasPrefix("rate=") {
                if let value = Double(piece.dropFirst(5)), value > 0 { sampleRate = value }
            } else if piece.hasPrefix("bits=") {
                if let value = Int(piece.dropFirst(5)), value > 0 { bits = value }
            }
        }
        return SourceFormat(
            isPCM: lower.contains("pcm"), sampleRate: sampleRate, bits: bits,
            container: lower.contains("wav") ? "wav" : "mp3")
    }

    /// Little-endian mono 16-bit PCM from the wire into a PCM buffer.
    private static func pcm16Buffer(data: Data, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let frames = data.count / 2
        guard frames > 0,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(frames)),
            let channel = buffer.int16ChannelData?[0]
        else { return nil }
        buffer.frameLength = AVAudioFrameCount(frames)
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            for index in 0..<frames {
                let low = UInt16(base.load(fromByteOffset: index * 2, as: UInt8.self))
                let high = UInt16(base.load(fromByteOffset: index * 2 + 1, as: UInt8.self))
                channel[index] = Int16(bitPattern: low | (high << 8))
            }
        }
        return buffer
    }

    /// mp3/wav chunks arrive as a whole file; decode it through a temp file.
    private static func decodedFileBuffer(data: Data, suffix: String) -> AVAudioPCMBuffer? {
        let url = URL.temporaryDirectory.appending(path: "paseo-audio-\(UUID().uuidString).\(suffix)")
        defer { try? FileManager.default.removeItem(at: url) }
        guard (try? data.write(to: url)) != nil,
            let file = try? AVAudioFile(forReading: url),
            let buffer = AVAudioPCMBuffer(
                pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
            (try? file.read(into: buffer)) != nil
        else { return nil }
        return buffer
    }

}
#endif
