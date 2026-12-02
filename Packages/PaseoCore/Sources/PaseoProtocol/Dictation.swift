import Foundation

// Daemon dictation streaming (DV2): the wire types for streaming mic PCM to the host's
// speech-to-text provider and receiving partial and final text.
//
// Source: packages/protocol/src/messages.ts `DictationStreamStartMessageSchema`,
// `DictationStreamChunkMessageSchema`, `DictationStreamFinishMessageSchema`,
// `DictationStreamCancelMessageSchema`, `DictationStreamAckMessageSchema`,
// `DictationStreamFinishAcceptedMessageSchema`, `DictationStreamPartialMessageSchema`,
// `DictationStreamFinalMessageSchema`, `DictationStreamErrorMessageSchema`.
// The client state machine and its timings are a port of
// `packages/app/src/dictation/dictation-stream-sender.ts`; the daemon side lives in
// `packages/server/src/server/dictation/dictation-stream-manager.ts`.
//
// The daemon drops a stream after an STT error and answers later chunks with
// `dictation_stream_error` instead of acks (b55955541), so a client must treat an error as
// terminal for that stream rather than waiting out a delivery timeout.

// MARK: - Constants

/// The dictation format and the client's timings, verbatim from upstream.
public enum DictationWire {
    /// `PCM_DICTATION_FORMAT` (`use-dictation.shared.ts`): 16-bit mono PCM at 16 kHz.
    public static let pcmFormat = "audio/pcm;rate=16000;bits=16"
    /// `DICTATION_DRAIN_IDLE_TIMEOUT_MS` (`dictation-stream-sender.ts`).
    public static let drainIdleTimeout: Duration = .seconds(30)
    /// `DEFAULT_SESSION_RPC_TIMEOUT_MS`, the wait for the stream's initial `ack(-1)`.
    public static let startTimeout: Duration = .seconds(30)
    /// `DEFAULT_DICTATION_FINISH_ACCEPT_TIMEOUT_MS`: how long to wait for
    /// `finish_accepted` (or the final text) after `dictation_stream_finish`.
    public static let finishAcceptTimeout: Duration = .seconds(30)
    /// `DEFAULT_DICTATION_FINISH_FALLBACK_TIMEOUT_MS`.
    public static let finishFallbackTimeout: Duration = .seconds(300)
    /// `DEFAULT_DICTATION_FINISH_TIMEOUT_GRACE_MS`, added to the daemon's adaptive budget.
    public static let finishGrace: Duration = .seconds(5)
    /// `MAX_CHUNKS_PER_FLUSH_TURN`: a long buffered recording replays in paced turns instead
    /// of one synchronous burst (`f0370a3c2`).
    public static let maxChunksPerFlushTurn = 128
}

// MARK: - Client -> daemon

// Source: messages.ts `DictationStreamStartMessageSchema`.
public struct DictationStreamStart: PaseoOutboundMessage {
    public static let type = "dictation_stream_start"
    public var dictationId: String
    public var format: String

    public init(dictationId: String, format: String = DictationWire.pcmFormat) {
        self.dictationId = dictationId
        self.format = format
    }
}

// Source: messages.ts `DictationStreamChunkMessageSchema`. `audio` is base64 PCM16.
public struct DictationStreamChunk: PaseoOutboundMessage {
    public static let type = "dictation_stream_chunk"
    public var dictationId: String
    public var seq: Int
    public var audio: String
    public var format: String

    public init(dictationId: String, seq: Int, audio: String, format: String = DictationWire.pcmFormat) {
        self.dictationId = dictationId
        self.seq = seq
        self.audio = audio
        self.format = format
    }
}

// Source: messages.ts `DictationStreamFinishMessageSchema`.
public struct DictationStreamFinish: PaseoOutboundMessage {
    public static let type = "dictation_stream_finish"
    public var dictationId: String
    public var finalSeq: Int

    public init(dictationId: String, finalSeq: Int) {
        self.dictationId = dictationId
        self.finalSeq = finalSeq
    }
}

// Source: messages.ts `DictationStreamCancelMessageSchema`.
public struct DictationStreamCancel: PaseoOutboundMessage {
    public static let type = "dictation_stream_cancel"
    public var dictationId: String

    public init(dictationId: String) {
        self.dictationId = dictationId
    }
}

// MARK: - Daemon -> client

// Source: messages.ts `DictationStreamAckMessageSchema`. `ackSeq == -1` acknowledges the
// stream start; every chunk is acked once the daemon has forwarded it in sequence.
public struct DictationStreamAckPayload: Decodable, Sendable, Hashable {
    public var dictationId: String
    public var ackSeq: Int

    public init(dictationId: String, ackSeq: Int) {
        self.dictationId = dictationId
        self.ackSeq = ackSeq
    }

    private enum K: String, CodingKey { case dictationId, ackSeq }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        dictationId = try c.decodeIfPresent(String.self, forKey: .dictationId) ?? ""
        ackSeq = try c.decodeIfPresent(Int.self, forKey: .ackSeq) ?? -1
    }
}

// Source: messages.ts `DictationStreamFinishAcceptedMessageSchema`. `timeoutMs` is the
// daemon's adaptive budget for the final transcript (see the manager's estimate).
public struct DictationStreamFinishAcceptedPayload: Decodable, Sendable, Hashable {
    public var dictationId: String
    public var timeoutMs: Int

    public init(dictationId: String, timeoutMs: Int) {
        self.dictationId = dictationId
        self.timeoutMs = timeoutMs
    }

    private enum K: String, CodingKey { case dictationId, timeoutMs }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        dictationId = try c.decodeIfPresent(String.self, forKey: .dictationId) ?? ""
        timeoutMs = try c.decodeIfPresent(Int.self, forKey: .timeoutMs) ?? 0
    }
}

// Source: messages.ts `DictationStreamPartialMessageSchema`. The running transcript across
// every committed segment, not just the newest one.
public struct DictationStreamPartialPayload: Decodable, Sendable, Hashable {
    public var dictationId: String
    public var text: String

    public init(dictationId: String, text: String) {
        self.dictationId = dictationId
        self.text = text
    }

    private enum K: String, CodingKey { case dictationId, text }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        dictationId = try c.decodeIfPresent(String.self, forKey: .dictationId) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
    }
}

// Source: messages.ts `DictationStreamFinalMessageSchema`.
public struct DictationStreamFinalPayload: Decodable, Sendable, Hashable {
    public var dictationId: String
    public var text: String
    public var debugRecordingPath: String?

    public init(dictationId: String, text: String, debugRecordingPath: String? = nil) {
        self.dictationId = dictationId
        self.text = text
        self.debugRecordingPath = debugRecordingPath
    }

    private enum K: String, CodingKey { case dictationId, text, debugRecordingPath }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        dictationId = try c.decodeIfPresent(String.self, forKey: .dictationId) ?? ""
        text = try c.decodeIfPresent(String.self, forKey: .text) ?? ""
        debugRecordingPath = try c.decodeIfPresent(String.self, forKey: .debugRecordingPath)
    }
}

// Source: messages.ts `DictationStreamErrorMessageSchema`.
public struct DictationStreamErrorPayload: Decodable, Sendable, Hashable {
    public var dictationId: String
    public var error: String
    public var retryable: Bool
    public var reasonCode: String?
    public var missingModelIds: [String]?
    public var debugRecordingPath: String?

    public init(
        dictationId: String, error: String, retryable: Bool, reasonCode: String? = nil,
        missingModelIds: [String]? = nil, debugRecordingPath: String? = nil
    ) {
        self.dictationId = dictationId
        self.error = error
        self.retryable = retryable
        self.reasonCode = reasonCode
        self.missingModelIds = missingModelIds
        self.debugRecordingPath = debugRecordingPath
    }

    private enum K: String, CodingKey {
        case dictationId, error, retryable, reasonCode, missingModelIds, debugRecordingPath
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        dictationId = try c.decodeIfPresent(String.self, forKey: .dictationId) ?? ""
        error = try c.decodeIfPresent(String.self, forKey: .error) ?? ""
        retryable = try c.decodeIfPresent(Bool.self, forKey: .retryable) ?? false
        reasonCode = try c.decodeIfPresent(String.self, forKey: .reasonCode)
        missingModelIds = try c.decodeIfPresent([String].self, forKey: .missingModelIds)
        debugRecordingPath = try c.decodeIfPresent(String.self, forKey: .debugRecordingPath)
    }
}

/// One routed daemon push. The host broadcasts each event to the live senders; the one whose
/// `dictationId` matches acts on it.
public enum DictationStreamServerEvent: Sendable, Equatable {
    case ack(dictationId: String, ackSeq: Int)
    case finishAccepted(dictationId: String, timeoutMs: Int)
    case partial(dictationId: String, text: String)
    case final(dictationId: String, text: String)
    case error(dictationId: String, error: String, retryable: Bool, reasonCode: String?)
}
