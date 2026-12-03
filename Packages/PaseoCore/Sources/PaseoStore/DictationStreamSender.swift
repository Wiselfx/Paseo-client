import Foundation
import PaseoKit
import PaseoProtocol

/// Broadcasts the daemon's `dictation_stream_*` pushes to every live sender. The host owns
/// one; the chat and draft composers each own a sender, exactly like upstream's one
/// `DictationStreamSender` per `useDictation` hook. Each message names its `dictationId`, so
/// a sender ignores every stream that is not its own.
@MainActor
final class DictationStreamDispatcher {
    private final class Entry {
        weak var sender: DictationStreamSender?
        init(_ sender: DictationStreamSender) { self.sender = sender }
    }

    private var entries: [Entry] = []

    func register(_ sender: DictationStreamSender) {
        prune()
        guard !entries.contains(where: { $0.sender === sender }) else { return }
        entries.append(Entry(sender))
    }

    func dispatch(_ event: DictationStreamServerEvent) {
        prune()
        for entry in entries { entry.sender?.receive(event) }
    }

    /// The daemon drops every stream with the socket. Send the captured audio again from
    /// seq 0 on the next connection, and let an in-flight finish fail instead of hanging.
    func connectionChanged(isConnected: Bool) {
        prune()
        for entry in entries { entry.sender?.handleConnection(isConnected: isConnected) }
    }

    private func prune() {
        entries.removeAll { $0.sender == nil }
    }
}

/// Streams dictation PCM to the host's speech-to-text provider and waits for the final
/// transcript. A port of `packages/app/src/dictation/dictation-stream-sender.ts`:
///
/// - PCM segments are buffered locally and replayed from seq 0 after a disconnect, so audio
///   captured during an outage is never lost (`c5d5441c9`).
/// - A stream starts only after the daemon's `ack(-1)`: chunks sent before the STT session is
///   connected are dropped by the daemon.
/// - Finish waits for the daemon's delivery acks, then for `dictation_stream_final`; the
///   daemon's adaptive `finish_accepted.timeout_ms` gets a 5 s grace. A `dictation_stream_error`
///   fails the wait immediately instead of surfacing as a delivery timeout (`b55955541`).
/// - A long buffered recording replays in turns of 128 chunks (`f0370a3c2`), never one
///   synchronous burst.
///
/// All state is main-actor confined. `client.send` is async, so one flush task at a time walks
/// the buffer; enqueues simply append while it runs.
@MainActor
public final class DictationStreamSender {
    public enum Failure: Error, Equatable, LocalizedError {
        case clientUnavailable
        case disconnected
        case startFailed(String)
        case deliveryTimedOut
        case finalTimedOut
        case stream(String)

        public var errorDescription: String? {
            switch self {
            case .clientUnavailable: return "The host is not available."
            case .disconnected: return "The connection to the host was lost."
            case .startFailed(let message): return message
            case .deliveryTimedOut: return "Timed out waiting for the dictation stream."
            case .finalTimedOut: return "Timed out waiting for the transcription."
            case .stream(let message): return message
            }
        }
    }

    public let format: String
    /// The daemon's running transcript for the live stream, newest value.
    public private(set) var partialText = ""
    /// Whether captured audio is being collected for a stream (cleared by `finish`/`clearAll`).
    public private(set) var isActive = false
    /// Called on the main actor whenever a partial for this stream arrives.
    public var onPartial: ((String) -> Void)?
    /// Chunks written to the socket on the current stream (diagnostics Voice check).
    public private(set) var sentChunkCount = 0
    /// Highest contiguous chunk seq the daemon acknowledged, -1 before any.
    public private(set) var lastAckSeq = -1
    /// The daemon's adaptive `finish_accepted` budget, when it answered.
    public private(set) var lastFinishAcceptedTimeoutMs: Int?

    private let client: any DaemonClient
    private let isConnected: @MainActor () -> Bool
    private let createDictationId: () -> String

    private var dictationId: String?
    private var segments: [String] = []
    private var sendSeq = 0
    private var acknowledgedSeq = -1
    private var streamReady = false
    private var streamFailure: Failure?
    private var flushTask: Task<Void, Never>?
    /// Bumped whenever the flush loop is replaced (reset, restart). A stale loop that wakes
    /// from a suspended `send` must not clear the newer loop's task reference.
    private var flushGeneration = 0

    private var startGeneration = 0
    /// Bumped by every reset, so an in-flight `finish` aborts instead of attaching its single
    /// `drainContinuation`/`finishContinuation` slot to a newer stream. Upstream's
    /// `waitForWithCancel` gives each waiter its own cancel handle; this port has one slot per
    /// wait, so a reset must invalidate the old wait before a new stream can install its own.
    private var finishGeneration = 0
    private var startTask: Task<Void, Never>?
    private var startWaiters: [String: CheckedContinuation<Void, Error>] = [:]
    private var earlyStartAcks: Set<String> = []

    private var drainContinuation: CheckedContinuation<Bool, Never>?
    private var drainTimeoutTask: Task<Void, Never>?
    /// Identifies the waiter the live timeout task belongs to. Cancelling the task is not
    /// enough: a cancelled `Task.sleep` returns at once, and if the next waiter has already
    /// installed its continuation, an unguarded timeout task resolves *that* waiter as a
    /// timeout. The live daemon test caught this as a burst of chunk acks followed by an
    /// immediate `deliveryTimedOut`.
    private var drainGeneration = 0

    private enum FinishSignal {
        case final(String)
        case error(String)
        case accepted(Int)
    }

    private var isFinishing = false
    private var finishContinuation: CheckedContinuation<FinishSignal?, Never>?
    private var finishTimeoutTask: Task<Void, Never>?
    /// Identifies the waiter `finishTimeoutTask` belongs to; see `drainGeneration`.
    private var finishWaiterGeneration = 0
    private var pendingFinishSignals: [FinishSignal] = []

    init(
        client: any DaemonClient,
        isConnected: @escaping @MainActor () -> Bool,
        format: String = DictationWire.pcmFormat,
        createDictationId: @escaping () -> String = { UUID().uuidString }
    ) {
        self.client = client
        self.isConnected = isConnected
        self.format = format
        self.createDictationId = createDictationId
    }

    // MARK: Segments

    /// Queues one base64 PCM16 segment. Capture stays safe: a send failure never throws here,
    /// and the audio stays buffered for the reconnect replay.
    public func enqueueSegment(_ base64PCM: String) {
        segments.append(base64PCM)
        isActive = true
        guard isConnected() else { return }
        if dictationId == nil {
            if startTask == nil { start() }
            return
        }
        flush()
    }

    /// The seq of the last captured segment (upstream `getFinalSeq`), -1 when empty.
    public func getFinalSeq() -> Int { segments.count - 1 }

    public var segmentCount: Int { segments.count }

    /// Drops the audio and stream state; the next recording starts clean.
    public func clearAll() {
        resetForReplay()
        segments.removeAll()
        partialText = ""
        isActive = false
    }

    /// Forgets the server-side stream but keeps the captured audio, so it can be replayed from
    /// seq 0 (a reconnect, or a retry after a transport failure).
    public func resetForReplay() {
        cancelFlush()
        failStartWaiters()
        startGeneration += 1
        finishGeneration += 1
        dictationId = nil
        sendSeq = 0
        acknowledgedSeq = -1
        streamReady = false
        streamFailure = nil
        earlyStartAcks.removeAll()
        resolveDrain(timedOut: false)
        if isFinishing {
            // A finish in flight (mid-send or waiting) fails now; the pending queue survives
            // so a finish that has not installed its waiter yet still sees the error.
            deliverFinishSignal(.error("The dictation stream was interrupted."))
            isFinishing = false
        }
    }

    // MARK: Stream lifecycle

    /// Starts a new stream (new `dictationId`) and replays every buffered segment from 0.
    /// The daemon answers `ack(-1)` only once its STT session is connected; chunks sent
    /// before that are dropped, so nothing is flushed until the ack arrives.
    public func restartStream(reason: String) async throws {
        _ = reason
        guard isConnected() else { return }
        cancelFlush()
        failStartWaiters()
        earlyStartAcks.removeAll()
        startGeneration += 1
        let generation = startGeneration
        let id = createDictationId()
        dictationId = id
        sendSeq = 0
        acknowledgedSeq = -1
        streamReady = false
        streamFailure = nil
        sentChunkCount = 0
        lastAckSeq = -1
        lastFinishAcceptedTimeoutMs = nil
        isActive = true

        do {
            try await client.send(DictationStreamStart(dictationId: id, format: format))
            try await waitForStartAck(id: id)
        } catch {
            guard generation == startGeneration, dictationId == id else { throw error }
            dictationId = nil
            sendSeq = 0
            acknowledgedSeq = -1
            streamReady = false
            resolveDrain(timedOut: false)
            throw error
        }
        guard generation == startGeneration, dictationId == id else { return }
        streamReady = true
        flush()
    }

    /// Stops the stream and returns the daemon's final transcript. Throws the daemon's own
    /// stream error when the STT session failed, so the composer shows that message rather
    /// than a generic timeout.
    public func finish() async throws -> String {
        // Captured before any await: a reset (disconnect, cancel, replay) bumps it, and the
        // finish then aborts rather than waiting on a stream that is no longer its own.
        let generation = finishGeneration
        guard isConnected() else {
            isActive = false
            resetForReplay()
            throw Failure.disconnected
        }
        if let startTask { await startTask.value }
        try throwIfFinishStale(generation)
        isActive = false
        try throwStreamFailure()
        if segments.isEmpty {
            cancel()
            return partialText
        }
        // A start can still be in flight when the user stops immediately; a fresh stream with
        // the same audio is simpler (and safer) than waiting on that one.
        if dictationId == nil || !streamReady {
            try await restartStream(reason: "finalize")
            try throwIfFinishStale(generation)
            isActive = false
        }
        try throwStreamFailure()
        guard let id = dictationId, streamReady else {
            throw Failure.startFailed("Failed to start the dictation stream.")
        }
        let finalSeq = segments.count - 1
        flush()
        try await waitForFlushDrain(finalSeq: finalSeq, generation: generation)
        return try await sendFinishAndAwaitFinal(
            id: id, finalSeq: finalSeq, generation: generation)
    }

    /// Fails an in-flight finish whose stream was reset under it. Without this, the old finish
    /// could observe the next stream's `dictationId`/`streamReady` and overwrite the shared
    /// continuation slots, dropping the live waiter into a delivery timeout.
    private func throwIfFinishStale(_ generation: Int) throws {
        guard generation == finishGeneration else { throw Failure.disconnected }
    }

    /// Drops a stream without waiting for a transcript; captured audio is released.
    public func cancel() {
        if isConnected(), let id = dictationId {
            let client = self.client
            Task { _ = try? await client.send(DictationStreamCancel(dictationId: id)) }
        }
        resetForReplay()
        isActive = false
        segments.removeAll()
        partialText = ""
    }

    /// Upstream's interruption path: tell the daemon this stream is over, then forget it while
    /// keeping the captured audio so Retry can replay it (unlike `cancel`, which drops it).
    public func abandonForReplay() {
        if isConnected(), let id = dictationId {
            let client = self.client
            Task { _ = try? await client.send(DictationStreamCancel(dictationId: id)) }
        }
        resetForReplay()
        isActive = false
    }

    // MARK: Daemon pushes

    func receive(_ event: DictationStreamServerEvent) {
        switch event {
        case .ack(let id, let ackSeq):
            handleAck(id: id, ackSeq: ackSeq)
        case .finishAccepted(let id, let timeoutMs):
            guard id == dictationId else { return }
            lastFinishAcceptedTimeoutMs = timeoutMs
            deliverFinishSignal(.accepted(timeoutMs))
        case .partial(let id, let text):
            guard id == dictationId else { return }
            partialText = text
            onPartial?(text)
        case .final(let id, let text):
            guard id == dictationId else { return }
            deliverFinishSignal(.final(text))
        case .error(let id, let message, _, let reasonCode):
            guard id == dictationId else { return }
            let detail = Self.streamText(message, reasonCode: reasonCode)
            if streamFailure == nil { streamFailure = .stream(detail) }
            finishStart(id: id, result: .failure(Failure.stream(detail)))
            resolveDrain(timedOut: false)
            deliverFinishSignal(.error(detail))
        }
    }

    func handleConnection(isConnected: Bool) {
        if isConnected {
            guard isActive, !segments.isEmpty else { return }
            Task { @MainActor [weak self] in
                _ = try? await self?.restartStream(reason: "reconnect")
            }
        } else if dictationId != nil {
            // The daemon dropped the stream with the socket. An in-flight finish learns it
            // here instead of waiting out its budget.
            resetForReplay()
        }
    }

    // MARK: Start

    private func start() {
        startTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await self.restartStream(reason: "enqueue")
            } catch {
                // Keep the audio. A reconnect or a later finish retries the stream.
            }
            self.startTask = nil
        }
    }

    private func handleAck(id: String, ackSeq: Int) {
        guard id == dictationId else { return }
        if ackSeq == -1 {
            guard !streamReady else { return }
            if startWaiters[id] != nil {
                finishStart(id: id, result: .success(()))
            } else {
                earlyStartAcks.insert(id)
            }
            return
        }
        if ackSeq > acknowledgedSeq { acknowledgedSeq = ackSeq }
        if ackSeq > lastAckSeq { lastAckSeq = ackSeq }
        resolveDrain(timedOut: false)
    }

    private func waitForStartAck(id: String) async throws {
        if earlyStartAcks.remove(id) != nil { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            startWaiters[id] = continuation
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: DictationWire.startTimeout)
                guard let self, self.startWaiters[id] != nil else { return }
                self.finishStart(
                    id: id,
                    result: .failure(
                        Failure.startFailed("Timed out waiting for the dictation stream to start.")))
            }
        }
    }

    private func finishStart(id: String, result: Result<Void, Error>) {
        guard let continuation = startWaiters.removeValue(forKey: id) else { return }
        continuation.resume(with: result)
    }

    private func failStartWaiters() {
        let waiters = startWaiters
        startWaiters.removeAll()
        for (_, continuation) in waiters {
            continuation.resume(
                throwing: Failure.startFailed("The dictation stream was reset."))
        }
    }

    // MARK: Flush

    private func hasPendingSegments() -> Bool {
        sendSeq < segments.count
    }

    private func hasPendingDelivery(finalSeq: Int) -> Bool {
        hasPendingSegments() || acknowledgedSeq < finalSeq
    }

    private func flush() {
        guard isConnected() else {
            if hasPendingSegments() { resetForReplay() }
            return
        }
        guard let id = dictationId, streamReady else { return }
        guard flushTask == nil else { return }
        flushGeneration += 1
        let generation = flushGeneration
        flushTask = Task { @MainActor [weak self] in
            await self?.flushLoop(id: id, generation: generation)
        }
    }

    private func flushLoop(id: String, generation: Int) async {
        while dictationId == id, flushGeneration == generation, streamReady, isConnected(),
            hasPendingSegments()
        {
            var sent = 0
            while hasPendingSegments(), sent < DictationWire.maxChunksPerFlushTurn {
                let seq = sendSeq
                let audio = segments[seq]
                do {
                    try await client.send(
                        DictationStreamChunk(
                            dictationId: id, seq: seq, audio: audio, format: format))
                } catch {
                    if flushGeneration == generation {
                        flushTask = nil
                        resetForReplay()
                    }
                    return
                }
                // A restart reset the stream while this send was suspended: the buffer now
                // belongs to a newer loop, and this one must not touch it.
                guard flushGeneration == generation, dictationId == id else { return }
                sendSeq = seq + 1
                sentChunkCount += 1
                sent += 1
            }
            if hasPendingSegments() { await Task.yield() }
        }
        guard flushGeneration == generation else { return }
        flushTask = nil
        resolveDrain(timedOut: false)
        if hasPendingSegments() { flush() }
    }

    private func cancelFlush() {
        flushGeneration += 1
        flushTask?.cancel()
        flushTask = nil
    }

    private func waitForFlushDrain(finalSeq: Int, generation: Int) async throws {
        while hasPendingDelivery(finalSeq: finalSeq) {
            try throwIfFinishStale(generation)
            try throwStreamFailure()
            guard isConnected() else { throw Failure.disconnected }
            guard dictationId != nil, streamReady else {
                throw Failure.startFailed("Failed to flush the dictation stream.")
            }
            let signaled = await waitForDrainSignal()
            // A reset resolves the drain waiter; this is the point where an orphaned finish
            // would otherwise loop into the new stream's state.
            try throwIfFinishStale(generation)
            try throwStreamFailure()
            if !signaled {
                resetForReplay()
                throw Failure.deliveryTimedOut
            }
            await Task.yield()
        }
    }

    private func waitForDrainSignal() async -> Bool {
        drainGeneration += 1
        let generation = drainGeneration
        return await withCheckedContinuation {
            (continuation: CheckedContinuation<Bool, Never>) in
            drainContinuation = continuation
            drainTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: DictationWire.drainIdleTimeout)
                guard let self, self.drainGeneration == generation,
                    self.drainContinuation != nil
                else { return }
                self.resolveDrain(timedOut: true)
            }
        }
    }

    private func resolveDrain(timedOut: Bool) {
        // Invalidate the waiter's timeout task before it can observe a newer continuation.
        drainGeneration += 1
        drainTimeoutTask?.cancel()
        drainTimeoutTask = nil
        let continuation = drainContinuation
        drainContinuation = nil
        continuation?.resume(returning: !timedOut)
    }

    /// `message (reasonCode)` when the daemon supplied a machine reason, else the message.
    private static func streamText(_ message: String, reasonCode: String?) -> String {
        guard let reasonCode = reasonCode?.trimmingCharacters(in: .whitespaces),
            !reasonCode.isEmpty
        else { return message }
        return "\(message) (\(reasonCode))"
    }

    private func throwStreamFailure() throws {
        guard let failure = streamFailure else { return }
        resetForReplay()
        throw failure
    }

    // MARK: Finish

    private func sendFinishAndAwaitFinal(
        id: String, finalSeq: Int, generation: Int
    ) async throws -> String {
        try throwIfFinishStale(generation)
        isFinishing = true
        pendingFinishSignals.removeAll()
        defer {
            isFinishing = false
            pendingFinishSignals.removeAll()
            finishTimeoutTask?.cancel()
            finishTimeoutTask = nil
        }

        do {
            try await client.send(
                DictationStreamFinish(dictationId: id, finalSeq: finalSeq))
        } catch {
            throw Failure.disconnected
        }
        try throwIfFinishStale(generation)

        // The daemon answers `finish_accepted` with its adaptive budget, or the final/error
        // can arrive directly. A 30 s miss falls back to the 5 min ceiling, as upstream does.
        switch await nextFinishSignal(timeout: DictationWire.finishAcceptTimeout) {
        case .final(let text)?:
            return text
        case .error(let message)?:
            throw Failure.stream(message)
        case .accepted(let timeoutMs)?:
            return try await awaitFinalOutcome(
                timeout: .milliseconds(timeoutMs) + DictationWire.finishGrace,
                generation: generation)
        case nil:
            return try await awaitFinalOutcome(
                timeout: DictationWire.finishFallbackTimeout, generation: generation)
        }
    }

    private func awaitFinalOutcome(timeout: Duration, generation: Int) async throws -> String {
        try throwIfFinishStale(generation)
        switch await nextFinishSignal(timeout: timeout) {
        case .final(let text)?:
            return text
        case .error(let message)?:
            throw Failure.stream(message)
        case .accepted(let timeoutMs)?:
            return try await awaitFinalOutcome(
                timeout: .milliseconds(timeoutMs) + DictationWire.finishGrace,
                generation: generation)
        case nil:
            resetForReplay()
            throw Failure.finalTimedOut
        }
    }

    private func nextFinishSignal(timeout: Duration?) async -> FinishSignal? {
        if !pendingFinishSignals.isEmpty { return pendingFinishSignals.removeFirst() }
        finishWaiterGeneration += 1
        let generation = finishWaiterGeneration
        return await withCheckedContinuation {
            (continuation: CheckedContinuation<FinishSignal?, Never>) in
            finishContinuation = continuation
            guard let timeout else { return }
            finishTimeoutTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: timeout)
                // A cancelled sleep returns at once; without this guard it can resolve the
                // next waiter (e.g. the final-outcome wait) as a timeout.
                guard let self, self.finishWaiterGeneration == generation,
                    self.finishContinuation != nil
                else { return }
                self.resumeFinish(nil)
            }
        }
    }

    private func deliverFinishSignal(_ signal: FinishSignal) {
        finishWaiterGeneration += 1
        if let continuation = finishContinuation {
            finishContinuation = nil
            finishTimeoutTask?.cancel()
            finishTimeoutTask = nil
            continuation.resume(returning: signal)
        } else if isFinishing {
            pendingFinishSignals.append(signal)
        }
    }

    private func resumeFinish(_ signal: FinishSignal?) {
        finishWaiterGeneration += 1
        finishTimeoutTask?.cancel()
        finishTimeoutTask = nil
        let continuation = finishContinuation
        finishContinuation = nil
        continuation?.resume(returning: signal)
    }
}
