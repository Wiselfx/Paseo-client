#if canImport(UIKit)
import AVFoundation
import PaseoStore
import Speech
import SwiftUI

/// M8d: dictation (`SFSpeechRecognizer` + `AVAudioEngine`, or the daemon's speech-to-text
/// stream), wired into the composer.
///
/// DV2: when the host advertises daemon dictation (`capabilities.voice.dictation`), mic PCM is
/// streamed to it as 16 kHz int16 mono chunks and its partial text rewrites the dictation
/// portion of the draft live; stopping waits for its final transcript. Otherwise the on-device
/// recognizer runs as before (preferring `requiresOnDeviceRecognition` when supported).
/// Permissions are requested only on first use; dictation stops on send, when the app leaves
/// the foreground, and — on the on-device path only — after ~2 s of silence. The daemon decides
/// its own segment commits, and upstream leaves stopping to the user on that path.
///
/// The level never reaches the main actor: the tap maps it with `AudioLevelMeter` straight into
/// `waveform` on the audio thread (H1 §3), and the bars read it from their own display link.
@MainActor @Observable
final class DictationController: NSObject {
    private(set) var isListening = false
    /// True between the tap on the mic and the engine actually running. A second tap while this
    /// is set cancels the start instead of building a second engine (two taps on one input node
    /// is an exception, not a second recording).
    private(set) var isStarting = false
    /// Permissions were denied. Inline note in the composer, with a Settings action.
    private(set) var isDenied = false
    /// A start that failed for a reason other than permission (engine, session, recognizer,
    /// daemon stream). Inline note in the composer; nil once the user retries or dismisses it.
    private(set) var failure: Failure?

    /// The inline note's copy. The title is upstream `message.dictation.failed`'s prefix; the
    /// message is the system's or daemon's own error description, never invented.
    struct Failure: Sendable, Equatable {
        var title: String
        var message: String
    }
    /// The dictation's live levels, drawn by `LiveWaveform` in the overlay.
    ///
    /// The only carrier of the level (E1 §2.4): a plain reference the renderer reads when it
    /// draws. An `@Observable` level here was read by the composer's body, so every audio buffer
    /// re-evaluated the whole composer.
    let waveform: LiveWaveformBuffer
    /// Maps and eases each tap buffer on the audio thread, into `waveform`.
    let meter: AudioLevelMeter
    /// One dB line a second, so a flat meter can be diagnosed from a log instead of a guess.
    private let levelLog = LevelLog()
    /// Seconds since recording started, to the whole second (the overlay's `mm:ss` timer).
    private(set) var duration: TimeInterval = 0

    /// The host that carries daemon dictation (DV2). Set by the chat screen and the draft
    /// composer. When nil, or when the host does not advertise dictation readiness, dictation
    /// stays on device.
    @ObservationIgnored var host: HostSession?

    /// The host assigns this once and mirrors the emitted text into the draft verbatim.
    var onDraft: ((String) -> Void)?

    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private var request: SFSpeechAudioBufferRecognitionRequest?
    @ObservationIgnored private var recognition: SFSpeechRecognitionTask?
    @ObservationIgnored private var sessionBase = ""
    @ObservationIgnored private var committed = ""
    @ObservationIgnored private var currentPartial = ""
    @ObservationIgnored private var lastHeard = Date.now
    @ObservationIgnored private var startedAt = Date.now
    /// Set once the recognizer returns any text; before that, silence is "not started yet".
    @ObservationIgnored private var hasHeardSpeech = false
    @ObservationIgnored private var silenceTask: Task<Void, Never>?
    /// The previous session teardown, kept so a new recording never activates the session while
    /// an older `setActive(false)` is still in flight.
    @ObservationIgnored private var pendingDeactivation: Task<Void, Never>?
    /// Bumped by every stop. A start that is still awaiting permissions or the session compares
    /// it after each await and tears its own half-built engine down instead of going live.
    @ObservationIgnored private var generation = 0
    /// The tap on the input node is installed (so removing it is safe; removing a tap that was
    /// never installed raises).
    @ObservationIgnored private var tapInstalled = false
    @ObservationIgnored private var audioObservers: [NSObjectProtocol] = []

    // DV2: the daemon stream path.
    /// This composer's sender, made on first use and reused across recordings.
    @ObservationIgnored private var daemonSender: DictationStreamSender?
    /// True between start and stop of a recording that streams to the daemon.
    @ObservationIgnored private var usesDaemonStream = false
    /// Converts mic buffers to the daemon's 16 kHz int16 mono format on its own queue.
    @ObservationIgnored private var capturePipeline: VoiceCapturePipeline?
    /// Carries whole PCM segments from the capture queue to the main actor in capture order.
    @ObservationIgnored private var pcmRelay: DictationPCMRelay?
    @ObservationIgnored private var pcmRelayTask: Task<Void, Never>?
    /// The relay consumer of a stopped recording, kept alive (not cancelled) so the buffered
    /// tail reaches the sender. The finish path waits for it; every discard path cancels it.
    @ObservationIgnored private var captureDrainTask: Task<Void, Never>?
    /// The in-flight stop/finish on the daemon path; callers that need the final transcript
    /// await it.
    @ObservationIgnored private var finishTask: Task<Void, Never>?
    /// Bumped by every start and every stop, so a late final from an earlier recording cannot
    /// overwrite a newer draft.
    @ObservationIgnored private var streamSession: UInt64 = 0

    override init() {
        let buffer = LiveWaveformBuffer()
        waveform = buffer
        meter = AudioLevelMeter(band: .dictation, buffer: buffer)
        super.init()
    }

    /// Whether a stop is waiting for the daemon's final transcript. The composer holds a send
    /// until it lands (DV2); the on-device path is always false.
    var waitsForDaemonFinalBeforeSend: Bool {
        usesDaemonStream || finishTask != nil
    }

    /// Capability gating (DV3): the host decides whether dictation may run now. Without a host
    /// (previews) the on-device path stays open. The composer checks the same rule to disable
    /// the mic; this guard is the backstop for a start that slips past it.
    private var canStartDictation: Bool { host?.canStartDictation ?? true }

    // MARK: Start / stop

    /// Toggles listening. `currentDraft` snapshots what was already typed.
    ///
    /// `isStarting` is raised here, synchronously, before the start hops to its Task: a second
    /// tap in the same frame must cancel the start (via the stop below), not queue a second one
    /// that the guard inside `start` then silently swallows.
    func toggle(currentDraft: String) {
        if isListening || isStarting {
            stop(keepingDraft: true)
        } else {
            // Capability gating (DV3): the host decides whether dictation may run now. The
            // composer also disables the mic, but a tap can slip past a host that just went away.
            guard canStartDictation else { return }
            // A daemon finish is still waiting for its final transcript; that transcript is this
            // recording's text. Upstream refuses a new start while processing
            // (`use-dictation.ts` `isProcessingRef`), because starting now would cancel the
            // pending finish and lose the accepted final. The next tap after it lands starts.
            guard finishTask == nil else { return }
            isStarting = true
            // Snapshot synchronously so a stop during permissions/start can restore the draft.
            sessionBase = currentDraft
            Task { await start(currentDraft: currentDraft) }
        }
    }

    private func start(currentDraft: String) async {
        guard !isListening, isStarting else { return }
        // DV3: a tap that gets here after the host went away (or reported dictation off) must
        // not start recording.
        guard canStartDictation else { isStarting = false; return }
        failure = nil
        streamSession &+= 1
        let generation = self.generation

        // DV2: stream to the host when it says dictation is ready; otherwise recognize here.
        let daemon = daemonStreamSender()

        // Permission prompts on first use only. Daemon dictation needs the microphone; only the
        // on-device recognizer also needs Speech Recognition.
        if daemon == nil {
            let speechAuthorized = await Self.requestSpeechAuthorization()
            guard generation == self.generation else { isStarting = false; return }
            guard speechAuthorized else {
                isStarting = false
                isDenied = true
                return
            }
        }
        let recordAuthorized = await AVAudioApplication.requestRecordPermission()
        guard generation == self.generation else { isStarting = false; return }
        guard recordAuthorized else {
            isStarting = false
            isDenied = true
            return
        }
        isDenied = false

        var recognizer: SFSpeechRecognizer?
        if daemon == nil {
            guard let available = SFSpeechRecognizer(locale: Locale.current),
                available.isAvailable
            else {
                isStarting = false
                failure = Failure(title: "Dictation", message: Self.unavailableMessage)
                return
            }
            recognizer = available
        }

        sessionBase = currentDraft
        committed = ""
        currentPartial = ""
        duration = 0
        meter.reset()
        finishTask?.cancel()
        finishTask = nil
        usesDaemonStream = daemon != nil
        if let daemon {
            daemon.clearAll()
            daemon.onPartial = { [weak self] text in self?.handleDaemonPartial(text) }
            daemonSender = daemon
        } else {
            daemonSender = nil
        }

        let engine = AVAudioEngine()
        var bufferRequest: SFSpeechAudioBufferRecognitionRequest?
        if let recognizer {
            let request = SFSpeechAudioBufferRecognitionRequest()
            request.shouldReportPartialResults = true
            if recognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = true
            }
            bufferRequest = request
        }

        // `setCategory` and `setActive` block on the audio server; on the main actor that is a
        // hang-risk fault (Xcode). The helpers are nonisolated statics, so they run off-main.
        await pendingDeactivation?.value
        guard generation == self.generation else { isStarting = false; return }
        pendingDeactivation = nil
        do {
            try await Self.activateSession()
        } catch {
            isStarting = false
            failure = Self.failure(for: error)
            return
        }
        guard generation == self.generation else {
            // Stopped while the session was coming up: give it straight back.
            pendingDeactivation = Task { await Self.deactivateSession() }
            isStarting = false
            return
        }

        if let bufferRequest {
            installTap(on: engine, request: bufferRequest)
        } else if daemon != nil {
            installDaemonTap(on: engine)
        }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            tearDown(engine: engine, request: bufferRequest, recognition: nil)
            discardDaemonCapture()
            isStarting = false
            failure = Self.failure(for: error)
            return
        }

        guard generation == self.generation else {
            // Stopped while the engine was starting: it is ours to release.
            tearDown(engine: engine, request: bufferRequest, recognition: nil)
            discardDaemonCapture()
            isStarting = false
            return
        }

        self.engine = engine
        self.request = bufferRequest
        lastHeard = Date.now
        startedAt = Date.now
        hasHeardSpeech = false

        if let recognizer, let bufferRequest {
            recognition = Self.startRecognition(recognizer, request: bufferRequest) {
                [weak self] text, isFinal, failed in
                Task { @MainActor in
                    guard let self else { return }
                    if let text { self.handle(text: text, isFinal: isFinal) }
                    if failed || isFinal { self.stop(keepingDraft: true) }
                }
            }
        } else if let daemon {
            do {
                try await daemon.restartStream(reason: "start")
            } catch {
                guard generation == self.generation else { return }
                tearDown(engine: engine, request: nil, recognition: nil)
                self.engine = nil
                self.request = nil
                discardDaemonCapture()
                isListening = false
                isStarting = false
                duration = 0
                meter.reset()
                pendingDeactivation = Task { await Self.deactivateSession() }
                daemon.cancel()
                failure = Self.failure(for: error)
                return
            }
            guard generation == self.generation else { return }
        }

        isListening = true
        isStarting = false
        observeAudioEvents()
        silenceTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(500))
                guard let self else { return }
                // Whole seconds only: the overlay's label reads `duration`, and writing a new
                // value twice a second would re-evaluate the composer for a digit that has not
                // changed.
                let whole = Date.now.timeIntervalSince(self.startedAt).rounded(.down)
                if whole != self.duration { self.duration = whole }
                // The daemon commits its own segments (and its own auto-commit timer); the
                // app leaves stopping to the user on that path, as upstream does. The silence
                // auto-stop belongs to the on-device recognizer only.
                guard !self.usesDaemonStream else { continue }
                // Before any words: wait up to 8 s for the user to start. After: 2.5 s of quiet.
                let limit: TimeInterval = self.hasHeardSpeech ? 2.5 : 8
                if Date.now.timeIntervalSince(self.lastHeard) > limit {
                    self.stop(keepingDraft: true)
                    return
                }
            }
        }
    }

    /// Stops capture and, on the daemon path, waits for the host's final transcript.
    func finish(keepingDraft: Bool) async {
        stop(keepingDraft: keepingDraft)
        if let task = finishTask { await task.value }
    }

    /// Cancels dictation and puts the draft back the way it was when recording started.
    func cancel() {
        let wasRecording = isListening || isStarting || engine != nil
        let hasPendingFinish = finishTask != nil
        guard wasRecording || hasPendingFinish else { return }
        let base = sessionBase
        if wasRecording {
            stop(keepingDraft: false)
        } else {
            // The recording already stopped and the daemon is still transcribing: discard it.
            streamSession &+= 1
            finishTask?.cancel()
            finishTask = nil
            captureDrainTask?.cancel()
            captureDrainTask = nil
            daemonSender?.cancel()
            daemonSender?.clearAll()
        }
        onDraft?(base)
    }

    /// Stops recording. On-device text lands in the draft immediately; the daemon's final
    /// transcript replaces its partial when it arrives.
    func stop(keepingDraft: Bool) {
        // Not dictating: nothing to stop, and emitting here would overwrite the typed draft
        // with the (empty) dictation snapshot — send() calls this before reading the draft.
        let wasRecording = isListening || isStarting || engine != nil
        guard wasRecording else { return }
        // A stop during the permission/tap start has no transcript to commit; emitting the
        // previous session's snapshot there would overwrite the draft with stale text.
        let hadCapture = isListening || engine != nil
        generation += 1
        streamSession &+= 1
        let session = streamSession
        isStarting = false
        silenceTask?.cancel()
        silenceTask = nil
        if let engine {
            tearDown(engine: engine, request: request, recognition: recognition)
        } else {
            removeAudioObservers()
        }
        engine = nil
        request = nil
        recognition = nil
        // Keep the consumer alive: its buffered tail belongs to this recording. The finish path
        // awaits it before `sender.finish()`; a discard path cancels it instead.
        stopDaemonCapture()
        isListening = false
        duration = 0
        meter.reset()
        // Off-main, like activation: `setActive(false)` waits on the audio server too.
        pendingDeactivation = Task { await Self.deactivateSession() }

        let streaming = usesDaemonStream
        usesDaemonStream = false
        if streaming, let sender = daemonSender {
            if keepingDraft {
                finishTask?.cancel()
                let drain = captureDrainTask
                finishTask = Task { @MainActor [weak self, sender, session, drain] in
                    // Every captured segment must be in the sender before `finish` computes
                    // `finalSeq`, or the last phoneme(s) never reach the daemon's STT.
                    await drain?.value
                    do {
                        let text = try await sender.finish()
                        guard let self, self.streamSession == session else { return }
                        self.handleDaemonFinal(text)
                        sender.clearAll()
                    } catch {
                        guard let self, self.streamSession == session else { return }
                        if !(error is CancellationError) {
                            self.failure = Self.failure(for: error)
                        }
                    }
                    if let self, self.streamSession == session { self.finishTask = nil }
                }
            } else {
                finishTask?.cancel()
                finishTask = nil
                captureDrainTask?.cancel()
                captureDrainTask = nil
                sender.cancel()
                sender.clearAll()
            }
            return
        }
        captureDrainTask?.cancel()
        captureDrainTask = nil
        if keepingDraft, hadCapture { emitDraft() }
    }

    /// Clears the inline failure note (the composer's dismiss/retry action).
    func dismissFailure() {
        failure = nil
    }

    /// One teardown for every failure path and for `stop`. Removing a tap that was never
    /// installed raises inside AVFoundation, so the flag guards it.
    private func tearDown(
        engine: AVAudioEngine, request: SFSpeechAudioBufferRecognitionRequest?,
        recognition: SFSpeechRecognitionTask?
    ) {
        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
            tapInstalled = false
        }
        engine.stop()
        request?.endAudio()
        recognition?.cancel()
        removeAudioObservers()
    }

    // MARK: Tap and level

    /// The tap delivers to the recognizer and to the meter. Nothing on this path touches the main
    /// actor: the level is mapped on the audio thread and written into `waveform`.
    private func installTap(
        on engine: AVAudioEngine, request: SFSpeechAudioBufferRecognitionRequest
    ) {
        let input = engine.inputNode
        // Read after the session is active: a format read before activation is 0 Hz on device
        // and the tap then delivers nothing.
        let format = input.outputFormat(forBus: 0)
        Self.installTap(
            on: input, format: format, request: request, meter: meter, levelLog: levelLog)
        tapInstalled = true
    }

    /// The daemon path's tap: `VoiceCapturePipeline` converts buffers to the 16 kHz int16 mono
    /// PCM the host expects (and feeds the meter) on its own queue; the relay carries whole
    /// coalesced segments to the main actor in capture order.
    private func installDaemonTap(on engine: AVAudioEngine) {
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let relay = DictationPCMRelay()
        pcmRelay = relay
        pcmRelayTask?.cancel()
        captureDrainTask?.cancel()
        captureDrainTask = nil
        pcmRelayTask = Task { @MainActor [weak self] in
            for await base64 in relay.stream {
                guard let self else { return }
                self.daemonSender?.enqueueSegment(base64)
            }
        }
        let pipeline = VoiceCapturePipeline(meter: meter) { _, pcm in
            relay.receive(pcm)
        }
        capturePipeline = pipeline
        Self.installPipelineTap(on: input, format: format, pipeline: pipeline)
        tapInstalled = true
    }

    /// Ends the daemon capture chain, losing no audio: `flushPending` waits for the pipeline's
    /// serial queue and delivers the coalescer's last interval, then `finish` closes the relay.
    /// The consumer is **not** cancelled — it drains the closed relay's buffered segments into
    /// the sender. It is handed to `captureDrainTask`, which the finish path awaits and every
    /// discard path cancels, so a cancelled recording can never enqueue into the sender late.
    private func stopDaemonCapture() {
        capturePipeline?.flushPending()
        capturePipeline = nil
        pcmRelay?.finish()
        pcmRelay = nil
        captureDrainTask = pcmRelayTask
        pcmRelayTask = nil
    }

    /// Ends capture and drops the tail: the recording is being discarded, so its last segments
    /// must not reach (or start a stream on) the sender.
    private func discardDaemonCapture() {
        stopDaemonCapture()
        captureDrainTask?.cancel()
        captureDrainTask = nil
    }

    private func handle(text: String, isFinal: Bool) {
        if !text.isEmpty {
            hasHeardSpeech = true
            lastHeard = Date.now
        }
        if isFinal {
            committed += (committed.isEmpty ? "" : " ") + text
            currentPartial = ""
        } else {
            currentPartial = text
        }
        emitDraft()
    }

    /// `dictation_stream_partial`: the daemon's running transcript for this recording. It is the
    /// whole transcript across committed segments, not an increment, so it replaces the partial.
    private func handleDaemonPartial(_ text: String) {
        guard usesDaemonStream else { return }
        if !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            hasHeardSpeech = true
        }
        lastHeard = Date.now
        currentPartial = text
        emitDraft()
    }

    /// `dictation_stream_final`: the committed transcript, replacing the last partial. An empty
    /// final falls back to the last partial, exactly like upstream's
    /// `handleStreamingTranscriptionSuccess` (a partial that never got committed still counts).
    private func handleDaemonFinal(_ text: String) {
        let final = text.trimmingCharacters(in: .whitespacesAndNewlines)
        committed =
            final.isEmpty
            ? currentPartial.trimmingCharacters(in: .whitespacesAndNewlines) : final
        currentPartial = ""
        emitDraft()
    }

    private func emitDraft() {
        let tail = (committed + currentPartial).trimmingCharacters(in: .whitespaces)
        var combined = sessionBase
        if !tail.isEmpty {
            if !combined.isEmpty, !combined.hasSuffix(" "), !combined.hasSuffix("\n") {
                combined += " "
            }
            combined += tail
        }
        onDraft?(combined)
    }

    // MARK: Interruptions and routes

    /// A call or Siri stops the recording and keeps what was heard; a microphone route change
    /// (AirPods in or out) kills the tap's format, so it ends there too rather than recording
    /// silence.
    private func observeAudioEvents() {
        guard audioObservers.isEmpty else { return }
        let center = NotificationCenter.default
        audioObservers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            Task { @MainActor in
                guard let self else { return }
                guard raw == AVAudioSession.InterruptionType.began.rawValue else { return }
                VoiceLog.log.info("dictation: interrupted, keeping the transcript")
                self.stop(keepingDraft: true)
            }
        })
        audioObservers.append(center.addObserver(
            forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil
        ) { [weak self] notification in
            let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor in
                guard let self else { return }
                switch raw {
                case AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
                    AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue:
                    VoiceLog.log.info("dictation: audio route changed, keeping the transcript")
                    self.stop(keepingDraft: true)
                default:
                    break
                }
            }
        })
    }

    private func removeAudioObservers() {
        for observer in audioObservers {
            NotificationCenter.default.removeObserver(observer)
        }
        audioObservers = []
    }

    // MARK: Messages

    /// Upstream `message.dictation.failed` (`en.ts`): "Dictation failed: {{error}}" — the
    /// banner's title is that prefix, its message the system's or daemon's description.
    private static func failure(for error: Error) -> Failure {
        Failure(
            title: "Dictation failed",
            message: (error as NSError).localizedDescription)
    }

    /// Proposed copy (see the ticket's final message): the recognizer is there but unusable.
    static let unavailableMessage = "Dictation is not available right now."

    // MARK: Daemon stream selection

    /// The sender for this composer, or nil to use the on-device recognizer. A sender is kept
    /// for the controller's life so its captured segments survive a reconnect.
    private func daemonStreamSender() -> DictationStreamSender? {
        guard let host, host.isDaemonDictationReady else { return nil }
        if let daemonSender { return daemonSender }
        let sender = host.makeDictationStreamSender()
        daemonSender = sender
        return sender
    }

    // MARK: Off-main callbacks
    //
    // Speech and AVAudio call these closures on their own queues. A closure written inside
    // this @MainActor class would inherit main-actor isolation and trap at runtime when
    // called off the main thread, so they are formed in nonisolated static functions.

    nonisolated private static func requestSpeechAuthorization() async -> Bool {
        await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0 == .authorized) }
        }
    }

    /// Both calls block on the audio server. Nonisolated, so the body runs on the cooperative
    /// pool rather than the main actor.
    nonisolated private static func activateSession() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord, mode: .measurement, options: [.duckOthers, .allowBluetoothHFP])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    /// Never deactivates the session realtime voice is recording through (E1 §3): dictation's
    /// teardown is deferred, so it can land milliseconds after voice mode activated the same
    /// shared session — which killed the mic mid-conversation.
    nonisolated private static func deactivateSession() async {
        let voiceOwnsSession = await MainActor.run { MicrophoneSessionOwner.voiceCaptureActive }
        guard !voiceOwnsSession else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        // Give the app its idle category back. `.measurement` without `.defaultToSpeaker` would
        // otherwise outlive the recording: `SoundCues` builds its engine once and only sets
        // `.ambient` on that first build, so after a single dictation every cue (and anything
        // else playing through that engine) comes out of the earpiece at call volume.
        try? session.setCategory(.ambient, options: [.mixWithOthers])
    }

    nonisolated private static func installTap(
        on input: AVAudioInputNode, format: AVAudioFormat,
        request: SFSpeechAudioBufferRecognitionRequest, meter: AudioLevelMeter,
        levelLog: LevelLog
    ) {
        nonisolated(unsafe) let request = request
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
            request.append(buffer)
            // One RMS on the audio thread, mapped and eased there, straight into the ring the
            // renderer reads. No main-actor hop per buffer (H1 §3).
            let level = rms(buffer)
            let eased = meter.push(rms: level)
            levelLog.log(rms: level, eased: eased)
        }
    }

    /// The daemon path's tap. `VoiceCapturePipeline` copies the buffer on the audio thread and
    /// converts/coalesces on its serial queue, so the main actor sees ~30 segments a second.
    nonisolated private static func installPipelineTap(
        on input: AVAudioInputNode, format: AVAudioFormat, pipeline: VoiceCapturePipeline
    ) {
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { @Sendable buffer, _ in
            pipeline.capture(buffer)
        }
    }

    /// `onResult(text, isFinal, failed)` runs on the recognizer's queue.
    nonisolated private static func startRecognition(
        _ recognizer: SFSpeechRecognizer, request: SFSpeechAudioBufferRecognitionRequest,
        onResult: @escaping @Sendable (String?, Bool, Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { @Sendable result, error in
            onResult(
                result?.bestTranscription.formattedString, result?.isFinal ?? false, error != nil)
        }
    }

    /// RMS of the first float channel — a level meter for the mic pulse.
    nonisolated static func rms(_ buffer: AVAudioPCMBuffer) -> Float {
        guard let channel = buffer.floatChannelData?[0] else { return 0 }
        let length = Int(buffer.frameLength)
        guard length > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<length {
            let sample = channel[index]
            sum += sample * sample
        }
        return sqrt(sum / Float(length))
    }
}

/// Carries whole PCM segments from the capture queue to the main actor **in capture order**.
/// `AsyncStream` is the ordered queue: `yield` is safe off-main, and the controller's single
/// consumer task reads FIFO — a per-segment `Task { @MainActor }` hop is not ordered by
/// contract, and reordered segments would corrupt the transcript.
final class DictationPCMRelay: @unchecked Sendable {
    let stream: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation

    init() {
        let parts = AsyncStream<String>.makeStream(bufferingPolicy: .unbounded)
        stream = parts.stream
        continuation = parts.continuation
    }

    func receive(_ data: Data) {
        guard !data.isEmpty else { return }
        continuation.yield(data.base64EncodedString())
    }

    func finish() {
        continuation.finish()
    }
}
#endif
