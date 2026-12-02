#if canImport(UIKit)
import AVFoundation
import Foundation
import PaseoProtocol
import PaseoStore

/// Settings → Diagnostics "Voice check": records four seconds through the same capture pipeline
/// voice and dictation use, streams it to the connected host exactly like dictation, and reports
/// every stage from permission to transcript. The report is the evidence a device failure needs;
/// the verdict names the first stage that did not work.
@MainActor
final class VoiceCheck {
    static let captureSeconds = 4.0

    struct Outcome {
        var report: String
        var verdict: String
    }

    func run(host: HostSession?) async -> Outcome {
        let session = AVAudioSession.sharedInstance()
        var permissionLabel: String
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            permissionLabel = "granted"
        case .denied:
            permissionLabel = "denied"
        case .undetermined:
            permissionLabel = "undetermined"
            _ = await AVAudioApplication.requestRecordPermission()
            switch AVAudioApplication.shared.recordPermission {
            case .granted: permissionLabel = "granted"
            case .denied: permissionLabel = "denied"
            case .undetermined: break
            @unknown default: break
            }
        @unknown default:
            permissionLabel = "unknown"
        }
        let granted = AVAudioApplication.shared.recordPermission == .granted

        var sessionError: String?
        var category = session.category.rawValue
        var mode = session.mode.rawValue
        var sampleRate = session.sampleRate
        var ioBuffer = session.ioBufferDuration
        var inputRoute = Self.route(session.currentRoute.inputs.first)
        var outputRoute = Self.route(session.currentRoute.outputs.first)

        if granted {
            do {
                try await Self.activate()
                category = session.category.rawValue
                mode = session.mode.rawValue
                sampleRate = session.sampleRate
                ioBuffer = session.ioBufferDuration
                inputRoute = Self.route(session.currentRoute.inputs.first)
                outputRoute = Self.route(session.currentRoute.outputs.first)
            } catch {
                sessionError = (error as NSError).localizedDescription
            }
        }

        let engine = AVAudioEngine()
        var engineError: String?
        var tapFormat = "—"
        var voiceProcessing = false
        var pipeline: VoiceCapturePipeline?
        var relay: DictationPCMRelay?
        var pump: Task<Void, Never>?
        var sender: DictationStreamSender?
        var hostConnected = false
        var stats = VoiceCapturePipeline.Stats()
        var tapInstalled = false

        if granted, sessionError == nil {
            voiceProcessing = await Self.enableVoiceProcessing(
                VoiceInputNodeBox(node: engine.inputNode))
            let format = engine.inputNode.outputFormat(forBus: 0)
            tapFormat = "\(format.sampleRate) Hz, \(format.channelCount) ch, "
                + "interleaved \(format.isInterleaved)"
            let meter = AudioLevelMeter(band: .voiceChat, buffer: LiveWaveformBuffer())
            let pcmRelay = DictationPCMRelay()
            relay = pcmRelay
            let capture = VoiceCapturePipeline(meter: meter) { _, pcm in
                pcmRelay.receive(pcm)
            }
            pipeline = capture
            if let host, case .connected = host.connection {
                hostConnected = true
                let streamSender = host.makeDictationStreamSender()
                sender = streamSender
                pump = Task { @MainActor in
                    for await base64 in pcmRelay.stream {
                        streamSender.enqueueSegment(base64)
                    }
                }
            }
            engine.inputNode.installTap(
                onBus: 0, bufferSize: 4096, format: format
            ) { @Sendable buffer, _ in
                capture.capture(buffer)
            }
            tapInstalled = true
            engine.prepare()
            do {
                try engine.start()
                try? await Task.sleep(for: .seconds(Self.captureSeconds))
            } catch {
                engineError = (error as NSError).localizedDescription
            }
        }

        if tapInstalled {
            engine.inputNode.removeTap(onBus: 0)
        }
        engine.stop()
        pipeline?.flushPending()
        stats = pipeline?.statsSnapshot() ?? VoiceCapturePipeline.Stats()
        relay?.finish()
        if let pump { await pump.value }
        let hadHost = hostConnected

        var transcript: String?
        var wireError: String?
        if let sender {
            do {
                transcript = try await sender.finish()
            } catch {
                wireError = (error as NSError).localizedDescription
            }
        }

        // Always give the audio session back, whatever happened above.
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.ambient, options: [.mixWithOthers])

        let voiceCapabilities = host?.serverInfo?.capabilities?.voice
        let daemonVersion = host?.serverInfo?.version ?? "unknown"
        let transcriptText = transcript?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let verdict = Self.verdict(
            granted: granted, sessionError: sessionError, engineError: engineError,
            stats: stats, hadHost: hadHost,
            chunks: sender?.sentChunkCount ?? 0, wireError: wireError,
            transcript: transcriptText)

        var lines: [String] = []
        lines.append("Paseo Client voice check")
        lines.append("Verdict: \(verdict)")
        lines.append("")
        lines.append("Microphone permission: \(permissionLabel)")
        lines.append("Audio session: category \(category), mode \(mode)")
        lines.append("Sample rate: \(Int(sampleRate.rounded())) Hz, IO buffer "
            + String(format: "%.1f ms", ioBuffer * 1000))
        lines.append("Input route: \(inputRoute)")
        lines.append("Output route: \(outputRoute)")
        if let sessionError { lines.append("Session error: \(sessionError)") }
        lines.append("Input format after VPIO: \(tapFormat)")
        lines.append("Voice processing (AEC): \(voiceProcessing ? "on" : "off")")
        if let engineError { lines.append("Engine error: \(engineError)") }
        lines.append("")
        lines.append("Buffers captured: \(stats.buffers)")
        lines.append("Input frames: \(stats.inputFrames) at "
            + "\(Int(stats.inputSampleRate.rounded())) Hz")
        lines.append("Peak: \(String(format: "%.1f", stats.peakDBFS)) dBFS, RMS: "
            + "\(String(format: "%.1f", stats.rmsDBFS)) dBFS")
        lines.append("Frames after conversion: \(stats.outputFrames)")
        lines.append("Empty conversions: \(stats.emptyConversions)")
        lines.append("Converter resets: \(stats.converterResets), errors: \(stats.converterErrors)")
        lines.append("Warm-up discarded: \(String(format: "%.2f", stats.discardedSeconds)) s "
            + "(expected 0)")
        lines.append("Chunks delivered to sender: \(stats.deliveredChunks) "
            + "(\(stats.deliveredBytes) bytes)")
        lines.append("")
        if hadHost {
            lines.append("Chunks sent: \(sender?.sentChunkCount ?? 0)")
            lines.append("Last ack seq: \(sender?.lastAckSeq ?? -1)")
            let timeout: String
            if let milliseconds = sender?.lastFinishAcceptedTimeoutMs {
                timeout = String(milliseconds)
            } else {
                timeout = "none"
            }
            lines.append("finish_accepted timeout: \(timeout) ms")
            if let wireError { lines.append("Wire error: \(wireError)") }
            lines.append("Transcript: "
                + (transcriptText.isEmpty ? "(empty)" : "\"\(transcriptText)\""))
        } else {
            lines.append("Host: not connected — local stages only, nothing was streamed.")
        }
        lines.append("")
        lines.append("Daemon: \(daemonVersion)")
        if let voiceCapabilities {
            lines.append("capabilities.voice.dictation: "
                + Self.capability(voiceCapabilities.dictation))
            lines.append("capabilities.voice.voice: "
                + Self.capability(voiceCapabilities.voice))
        } else {
            lines.append("capabilities.voice: not reported")
        }
        return Outcome(report: lines.joined(separator: "\n"), verdict: verdict)
    }

    // MARK: Verdict

    private static func verdict(
        granted: Bool, sessionError: String?, engineError: String?,
        stats: VoiceCapturePipeline.Stats, hadHost: Bool, chunks: Int,
        wireError: String?, transcript: String
    ) -> String {
        if !granted { return "FAIL — microphone permission" }
        if sessionError != nil { return "FAIL — audio session" }
        if engineError != nil { return "FAIL — audio engine" }
        if stats.inputFrames == 0 { return "FAIL — no microphone buffers" }
        if stats.outputFrames == 0 { return "FAIL — conversion produced no PCM" }
        if !hadHost { return "OK locally — no host connected" }
        if chunks == 0 { return "FAIL — nothing reached the wire" }
        if wireError != nil { return "FAIL — wire" }
        if transcript.isEmpty { return "FAIL — transcript empty" }
        return "OK"
    }

    // MARK: Helpers

    private static func route(_ port: AVAudioSessionPortDescription?) -> String {
        guard let port else { return "none" }
        return "\(port.portType.rawValue) (\(port.portName))"
    }

    private static func capability(_ state: ServerCapabilityState) -> String {
        "enabled \(state.enabled), reason \"\(state.reason)\""
    }

    nonisolated private static func activate() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord, mode: .voiceChat,
            options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP])
        try session.setActive(true, options: .notifyOthersOnDeactivation)
    }

    nonisolated private static func enableVoiceProcessing(_ box: VoiceInputNodeBox) async -> Bool {
        do {
            try box.node.setVoiceProcessingEnabled(true)
            return true
        } catch {
            return false
        }
    }
}
#endif
