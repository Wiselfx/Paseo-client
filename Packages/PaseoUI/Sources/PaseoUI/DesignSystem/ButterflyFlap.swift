#if canImport(UIKit)
import CoreGraphics
import Foundation

/// The butterfly loader's motion as pure functions of time, so the drawing stays a dumb fill and
/// the numbers can be checked without a renderer.
///
/// The wings fold about the hinge line the stroke's own crossings sit on (`hingeStart` to
/// `hingeEnd`, in the logo's 700 × 700 space): each half is scaled across that line about the line,
/// so the two halves stay joined wherever the stroke crosses it. A wing closes briskly, opens
/// fully and rests there a moment (a glide), and the lower wing lags the upper by a tenth of a
/// beat so the pair reads as one soft beat, not a mechanical squash. On mount the wings unfold and
/// the mark fades in, over `unfold` seconds.
enum ButterflyFlap {
    /// One full beat (close, open, rest), in seconds. Calm: under one beat a second.
    static let period: Double = 1.6
    /// How long the mark takes to form on mount.
    static let unfold: Double = 0.7
    /// How far a closed wing is scaled across the hinge: 1 is open, `1 - depth` is closed.
    static let depth: Double = 0.4
    /// How far the lagging lower wing trails the upper, as a fraction of a beat.
    static let lowerLag: Double = 0.1
    /// The most the whole mark rises with the open wings, in points. Under a point: it must not
    /// reach the canvas edge.
    static let lift: Double = 0.5
    /// A wing's scale at the first instant of the intro, as a fraction of its full scale.
    static let unfoldFrom: Double = 0.35

    /// The hinge line, in the logo's path space. Crossing points of the stroke sit on it.
    static let hingeStart = CGPoint(x: 140, y: 300)
    static let hingeEnd = CGPoint(x: 500, y: 560)

    struct Pose: Equatable {
        /// Scale of the upper (right-hand) wing across the hinge; 1 is fully open.
        var upper: Double
        /// Scale of the lower (left-hand) wing across the hinge.
        var lower: Double
        /// Rise of the whole mark, in points; positive is up.
        var lift: Double
        var opacity: Double

        /// Both wings open, nothing moving: Reduce Motion's mark, and the pose a beat rests in.
        static let open = Pose(upper: 1, lower: 1, lift: 0, opacity: 1)
    }

    /// The pose `time` seconds after the loader mounted.
    static func pose(at time: Double) -> Pose {
        let time = max(0, time)
        let formed = smooth(time / unfold)
        let unfolded = unfoldFrom + (1 - unfoldFrom) * formed
        let upperOpen = openness(at: time, lag: 0)
        let lowerOpen = openness(at: time, lag: lowerLag)
        return Pose(
            upper: unfolded * (1 - depth * (1 - upperOpen)),
            lower: unfolded * (1 - depth * (1 - lowerOpen)),
            lift: lift * (2 * lowerOpen - 1) * formed,
            opacity: smooth(time / (unfold / 2)))
    }

    /// 1 with the wing open, 0 closed. The raised cosine is clipped near its crest so the wing
    /// rests open for a fifth of the beat.
    private static func openness(at time: Double, lag: Double) -> Double {
        let phase = time / period - lag
        let wave = (1 + cos(2 * .pi * phase)) / 2
        return smooth(wave / 0.8)
    }

    /// Smoothstep on 0...1, clamped.
    private static func smooth(_ value: Double) -> Double {
        let x = min(max(value, 0), 1)
        return x * x * (3 - 2 * x)
    }
}
#endif
