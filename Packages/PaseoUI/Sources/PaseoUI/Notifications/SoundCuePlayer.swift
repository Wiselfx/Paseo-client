#if canImport(UIKit)
import AVFoundation
import Foundation
import PaseoStore

@MainActor
public final class SoundCuePlayer {
    public static let shared = SoundCuePlayer()

    private var engine: AVAudioEngine?
    private var node: AVAudioPlayerNode?
    /// True once the ambient session was configured for cues; voice capture can delay this.
    private var sessionConfigured = false
    private var pending: SoundCueKind?
    private var flushTask: Task<Void, Never>?

    private init() {}

    /// Plays the cue for these intents, if any. Agent intents only (`finished` →
    /// completion, `permission` → permission); everything else is silent. The cue decision
    /// itself is `AttentionCenter`'s — this only sounds what it queued.
    public func playCues(for intents: [AttentionIntent]) {
        guard SoundCueLevel.current().gain > 0 else { return }
        var kind: SoundCueKind?
        for intent in intents {
            guard intent.target.kind == .agent else { continue }
            switch intent.reason {
            case "permission": kind = .permission
            case "finished": kind = kind == .permission ? .permission : .completion
            default: break
            }
        }
        guard let kind else { return }
        queue(kind)
    }

    /// Two cues inside 200 ms are one moment; permission takes it (DSH `queue`/`flush`).
    private func queue(_ kind: SoundCueKind) {
        if pending == .permission, kind == .completion { return }
        pending = kind
        guard flushTask == nil else { return }
        flushTask = Task { [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(200))
            } catch {
                return
            }
            guard let self else { return }
            self.flushTask = nil
            guard let kind = self.pending else { return }
            self.pending = nil
            await self.play(kind)
        }
    }

    /// Plays one cue: the session is prepared once, off the main actor, and skipped while realtime
    /// voice capture owns it (the cue then rides the existing record session).
    private func play(_ kind: SoundCueKind) async {
        guard let buffer = Self.buffer(for: kind) else { return }
        let (engine, node) = attachEngineIfNeeded()
        await configureSessionIfNeeded()
        node.volume = SoundCueLevel.current().gain * Self.headroom
        node.scheduleBuffer(buffer, completionHandler: nil)
        if !engine.isRunning {
            try? engine.start()
        }
    }

    /// The engine + node, created once. The session is configured separately, off main.
    private func attachEngineIfNeeded() -> (AVAudioEngine, AVAudioPlayerNode) {
        if let engine, let node { return (engine, node) }
        let engine = AVAudioEngine()
        let node = AVAudioPlayerNode()
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: nil)
        self.engine = engine
        self.node = node
        return (engine, node)
    }

    /// The ambient, mixing session, configured once and off the main actor: `setCategory` and
    /// `setActive` wait on the audio server, which is the documented main-actor hang risk. While
    /// realtime voice captures, the category belongs to the mic, so a cue plays on it untouched.
    private func configureSessionIfNeeded() async {
        guard !MicrophoneSessionOwner.voiceCaptureActive else { return }
        guard !sessionConfigured else { return }
        sessionConfigured = await Task.detached(priority: .userInitiated) {
            let session = AVAudioSession.sharedInstance()
            do {
                try session.setCategory(.ambient, mode: .default, options: [.mixWithOthers])
                try session.setActive(true)
                return true
            } catch {
                return false
            }
        }.value
    }

    // MARK: Voices (DSH synth.ts, at DSH's gain headroom)

    /// The two system files peak near a third of full scale; both voices sit under that.
    private static let headroom: Float = 0.55
    private static let sampleRate = 44_100.0

    static func buffer(for kind: SoundCueKind) -> AVAudioPCMBuffer? {
        switch kind {
        case .permission:
            // Pop: blips at 0/0.07/0.145 s from 560/500/470 Hz, weights 1/0.55/0.3.
            let voices: [(offset: Double, start: Double, peak: Double)] = [
                (0, 560, 0.5), (0.07, 500, 0.275), (0.145, 470, 0.15),
            ]
            return render(voices: voices.map { ($0.offset, $0.start, $0.start * 0.55, $0.peak) })
        case .completion:
            // Tink: 760→690 Hz over 55 ms plus a 1520 Hz harmonic.
            return render(voices: [(0, 760, 690, 0.72), (0, 1520, 1520, 0.1152)])
        }
    }

    /// One decaying sine per voice: exponential pitch ramp, exponential envelope. Mirrors
    /// DSH's `voice(start, end, attack, decay, peak)` with attack 2-4 ms.
    private static func render(
        voices: [(offset: Double, start: Double, end: Double, peak: Double)]
    ) -> AVAudioPCMBuffer? {
        let synthesisRate = sampleRate
        let duration = (voices.map(\.offset).max() ?? 0) + 0.2
        let frameCount = AVAudioFrameCount(duration * synthesisRate)
        guard let format = AVAudioFormat(standardFormatWithSampleRate: synthesisRate, channels: 1),
            let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
            let channels = buffer.floatChannelData
        else {
            // An optional cue is not worth crashing the app for; skip it.
            return nil
        }
        buffer.frameLength = frameCount
        // Voice samples accumulate into a zeroed channel, so the tail past the last voice is
        // silent rather than whatever the allocation happened to hold.
        channels[0].update(repeating: 0, count: Int(frameCount))
        for voice in voices {
            let attack = 0.003 * synthesisRate
            let decay = 0.09 * synthesisRate
            let total = Int((attack + decay))
            let startFrame = Int(voice.offset * synthesisRate)
            var phase = 0.0
            for n in 0..<total {
                let at = Double(n)
                let start = voice.start
                let end = voice.end
                // Frequency ramps exponentially from start to end across attack+decay.
                let t = min(at / Double(total), 1)
                let freq = start * pow(end / start, t)
                phase += 2 * Double.pi * freq / synthesisRate
                let peak = voice.peak
                let envelope: Double
                if at < attack {
                    envelope = peak * (at / attack)
                } else {
                    envelope = peak * pow(0.0002 / max(peak, 0.0002), (at - attack) / decay)
                }
                let index = startFrame + n
                guard index < Int(frameCount) else { break }
                channels[0][index] += Float(sin(phase) * envelope)
            }
        }
        return buffer
    }
}
#endif
