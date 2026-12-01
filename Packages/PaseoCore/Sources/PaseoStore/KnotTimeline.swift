import Foundation

/// The "Letting Go" v3.1 timeline, shared by the store and the view. Every phase is a pure
/// function of time; nothing here stores animation state. Seconds are measured on the same
/// wall-clock epoch the audio engine stamps levels with (`Date.now.timeIntervalSince1970`).
public enum KnotTimeline {
    // MARK: Voice

    /// The Pen of Light finishes the mark.
    public static let writeEnd = 1.05
    /// Breath ends and grip begins (the hook tip's ember cools through this).
    public static let voiceGripStart = 1.27
    /// Grip reaches 1 exactly as the pull starts.
    public static let voiceGripEnd = 1.51
    public static let voicePullStart = 1.51
    public static let voicePullEnd = 3.56
    public static let voiceReleaseStart = 3.24
    public static let voiceReleaseEnd = 3.94
    public static let voiceLiveStart = 3.50
    public static let voiceLiveEnd = 3.86
    public static let voiceIntroEnd = voiceLiveEnd

    // MARK: Dictation

    public static let dictationBloomEnd = 0.30
    public static let dictationGripStart = 0.30
    public static let dictationGripEnd = 0.50
    public static let dictationPullStart = 0.50
    public static let dictationPullEnd = 2.30
    public static let dictationReleaseStart = 2.06
    public static let dictationReleaseEnd = 2.70
    public static let dictationLiveStart = 2.28
    public static let dictationLiveEnd = 2.64
    public static let dictationIntroEnd = dictationLiveEnd

    /// The `env_flat` shoulders of the voice pull: a soft lift-off and a long settle.
    public static let pullEaseA = 0.34
    public static let pullEaseB = 0.44

    /// The slot the motion was timed against (a 393 pt phone: slot 273, line 263). Every clock in
    /// this file is in "design seconds" at that length. A wider slot travels further in the same
    /// time, so the renderer divides real time by `motionScale` to keep the measured peak point
    /// speed (1.59 pt/frame pull, 1.97 exit) inside the 2 pt per 120 Hz frame budget. Narrower
    /// slots keep the designed timing exactly: the budget only ever binds above the reference.
    public static let referenceLineLength = 263.0

    public static func motionScale(lineLength L: Double) -> Double {
        max(1, L / referenceLineLength)
    }

    public static func clamp(_ x: Double, _ low: Double = 0, _ high: Double = 1) -> Double {
        min(max(x, low), high)
    }

    public static func smoothstep(_ x: Double) -> Double {
        let c = clamp(x)
        return c * c * (3 - 2 * c)
    }

    public static func smootherstep(_ x: Double) -> Double {
        let c = clamp(x)
        return c * c * c * (c * (c * 6 - 15) + 10)
    }

    /// C1 flat-top velocity profile with cosine shoulders (position in 0…1, velocity zero at
    /// both ends, flat through the middle).
    public static func envFlat(_ u: Double, _ a: Double, _ b: Double) -> Double {
        let x = clamp(u)
        let total = 1 - a / 2 - b / 2
        let value: Double
        if x < a {
            value = (x - (a / .pi) * sin(.pi * x / a)) / 2
        } else if x > 1 - b {
            let v = 1 - x
            value = total - (v - (b / .pi) * sin(.pi * v / b)) / 2
        } else {
            value = a / 2 + (x - a)
        }
        return value / total
    }

    public static func pullProgress(_ t: Double, kind: ComposerKnotKind) -> Double {
        let start = kind == .voice ? voicePullStart : dictationPullStart
        let end = kind == .voice ? voicePullEnd : dictationPullEnd
        return clamp((t - start) / (end - start))
    }

    public static func gripProgress(_ t: Double, kind: ComposerKnotKind) -> Double {
        let start = kind == .voice ? voiceGripStart : dictationGripStart
        let end = kind == .voice ? voiceGripEnd : dictationGripEnd
        return smoothstep((t - start) / (end - start))
    }

    public static func pullStart(kind: ComposerKnotKind) -> Double {
        kind == .voice ? voicePullStart : dictationPullStart
    }

    public static func pullEnd(kind: ComposerKnotKind) -> Double {
        kind == .voice ? voicePullEnd : dictationPullEnd
    }

    public static func releaseWindow(kind: ComposerKnotKind) -> (start: Double, end: Double) {
        kind == .voice
            ? (voiceReleaseStart, voiceReleaseEnd)
            : (dictationReleaseStart, dictationReleaseEnd)
    }

    public static func liveWindow(kind: ComposerKnotKind) -> (start: Double, end: Double) {
        kind == .voice
            ? (voiceLiveStart, voiceLiveEnd)
            : (dictationLiveStart, dictationLiveEnd)
    }

    public static func introEnd(kind: ComposerKnotKind) -> Double {
        kind == .voice ? voiceIntroEnd : dictationIntroEnd
    }

    /// The live ramp begins at the later of readiness and the designed hand-off, and always
    /// takes the designed 0.36 s so a late mic holds the line instead of popping.
    public static func liveProgress(t: Double, ready: Double, kind: ComposerKnotKind) -> Double {
        let window = liveWindow(kind: kind)
        let start = max(ready, window.start)
        let span = max(window.end - window.start, 1e-3)
        return smoothstep((t - start) / span)
    }

    /// Release wave envelope: a smooth 0.18 s rise and a 0.40 s fall, zero at both ends.
    public static func releaseAlpha(t: Double, u: Double, kind: ComposerKnotKind) -> Double {
        let window = releaseWindow(kind: kind)
        guard t >= window.start, t <= window.end, u > 0.55 else { return 0 }
        return smoothstep((t - window.start) / 0.18)
            * (1 - smoothstep((t - (window.end - 0.40)) / 0.40))
    }

    /// Late-mic hold: the line is already formed and only its opacity breathes.
    public static func holdOpacity(t: Double, kind: ComposerKnotKind) -> Double {
        let intro = introEnd(kind: kind)
        return 0.85 - 0.06 * (1 - cos(2 * .pi * max(t - intro, 0) / 2.4)) / 2
    }

    /// Exit gather: `D = 0.46 + 0.36·u0`, then a 0.18 s rest and a 0.20 s fade. A mid-write stop
    /// has no whole mark to gather to: the written part freezes and evaporates over 0.50 s.
    public static func exitDuration(exitT: Double, kind: ComposerKnotKind) -> Double {
        if kind == .voice, exitT < writeEnd { return 0.50 }
        return 0.46 + 0.36 * pullProgress(exitT, kind: kind) + 0.18 + 0.20
    }

    /// The gather alone (without the rest and fade).
    public static func exitGatherDuration(exitT: Double, kind: ComposerKnotKind) -> Double {
        0.46 + 0.36 * pullProgress(exitT, kind: kind)
    }
}
