#if canImport(UIKit)
import CoreGraphics
import Foundation
import PaseoStore

/// The frame model: intro/pull/release points, the live string and the exit gather. Every
/// function is pure — its output depends only on the arguments and the level passed in — and
/// writes into a caller-owned buffer so the renderer does not allocate per frame.
enum KnotMotion {
    /// The two fingertip lights are emitted from the same array as the string's ends. This
    /// accessor exists so the invariant is testable and the drawing cannot drift.
    static func lightCentres(_ points: [CGPoint]) -> (CGPoint, CGPoint) {
        (points[0], points[points.count - 1])
    }

    /// The lights in canvas space: the same model points, translated once by the slot origin.
    /// The renderer draws through this so a light can never be painted in a different coordinate
    /// space from the string (the v3 raster bug), and a test can pin that transform.
    static func emberCentres(
        _ points: [CGPoint], origin: CGPoint
    ) -> (CGPoint, CGPoint) {
        let ends = lightCentres(points)
        return (
            CGPoint(x: origin.x + ends.0.x, y: origin.y + ends.0.y),
            CGPoint(x: origin.x + ends.1.x, y: origin.y + ends.1.y))
    }

    struct LiveState {
        var level: Double
        var mix: Double
        var opacity: Double
        var wave: Double
    }

    /// The intro/pull/release shape at `t` (release wave included).
    @discardableResult
    static func introPoints(
        kind: ComposerKnotKind, t: Double, lineLength L: Double, ready: Double,
        into output: inout [CGPoint]
    ) -> (u: Double, grip: Double, width: Double) {
        let u = KnotTimeline.pullProgress(t, kind: kind)
        let grip = KnotTimeline.gripProgress(t, kind: kind)
        if u >= 1 {
            KnotGeometry.linePoints(lineLength: L, into: &output)
        } else {
            KnotGeometry.unknot(u: u, lineLength: L, grip: grip, into: &output)
        }
        for index in 0..<KnotGeometry.count {
            let offset = KnotGeometry.releaseOffset(t: t, kind: kind, u: u, index: index)
            if offset != 0 {
                output[index].y += CGFloat(offset)
            }
        }
        return (u, grip, KnotGeometry.threadWidth(u))
    }

    /// The live string at `t`: the exact line plus the faded, breathing wave.
    static func livePoints(
        kind: ComposerKnotKind, t: Double, lineLength L: Double, ready: Double,
        userLevel: Double, assistantLevel: Double, muted: Bool,
        into output: inout [CGPoint]
    ) -> LiveState {
        let user = muted ? 0 : min(max(userLevel, 0), 1)
        let assistant = muted ? 0 : min(max(assistantLevel, 0), 1)
        let mix = muted ? 0 : KnotGeometry.smoothstep((assistant - user) / 0.20)
        let level = user * (1 - mix) + assistant * mix
        let wave = KnotTimeline.liveProgress(t: t, ready: ready, kind: kind)
        // The base is the intro shape at this time, not a bare line: the release wave and the
        // last curl are still finishing during the 3.50–3.86 hand-off, and the live wave is
        // added on top of that exact frame.
        _ = introPoints(kind: kind, t: t, lineLength: L, ready: ready, into: &output)
        if wave > 0 {
            for index in 0..<KnotGeometry.count {
                let arc = KnotGeometry.s[index]
                let userWave = KnotGeometry.waveOffset(
                    s: arc, t: t, level: user, assistant: false)
                let assistantWave = KnotGeometry.waveOffset(
                    s: arc, t: t, level: assistant, assistant: true)
                output[index].y += CGFloat((userWave * (1 - mix) + assistantWave * mix) * wave)
            }
        }
        return LiveState(
            level: level, mix: mix, opacity: KnotGeometry.inkOpacity, wave: wave)
    }

    struct ExitState {
        var u0: Double
        var q: Double
        var width: Double
        var opacity: Double
    }

    /// The exit gather: every point travels home to the mark. `stamp` is scratch space for the
    /// stop frame (`Pst`); pass a second 257-point buffer.
    @discardableResult
    static func exitPoints(
        kind: ComposerKnotKind, t: Double, exitT: Double, lineLength L: Double, ready: Double,
        userLevel: Double, assistantLevel: Double, muted: Bool,
        into output: inout [CGPoint], stamp: inout [CGPoint]
    ) -> ExitState {
        let u0 = KnotTimeline.pullProgress(exitT, kind: kind)
        _ = introPoints(kind: kind, t: exitT, lineLength: L, ready: ready, into: &stamp)
        let gather = KnotTimeline.exitGatherDuration(exitT: exitT, kind: kind)
        let tau = KnotTimeline.clamp((t - exitT) / gather)
        let q = 1 - KnotTimeline.envFlat(tau, 0.26, 0.34)
        for index in 0..<KnotGeometry.count {
            let home = KnotGeometry.mark[index]
            output[index] = CGPoint(
                x: CGFloat(Double(home.x) + q * (Double(stamp[index].x) - Double(home.x))),
                y: CGFloat(Double(home.y) + q * (Double(stamp[index].y) - Double(home.y))))
        }

        let wave = KnotTimeline.liveProgress(t: exitT, ready: ready, kind: kind)
            * q * (1 - KnotTimeline.smoothstep((t - exitT) / 0.24))
        let user = muted ? 0 : min(max(userLevel, 0), 1)
        let assistant = muted ? 0 : min(max(assistantLevel, 0), 1)
        if wave > 0.003, user > 0 || assistant > 0 {
            let mix = muted ? 0 : KnotGeometry.smoothstep((assistant - user) / 0.20)
            for index in 0..<KnotGeometry.count {
                let arc = KnotGeometry.s[index]
                let userWave = KnotGeometry.waveOffset(
                    s: arc, t: t, level: user, assistant: false)
                let assistantWave = KnotGeometry.waveOffset(
                    s: arc, t: t, level: assistant, assistant: true)
                output[index].y += CGFloat((userWave * (1 - mix) + assistantWave * mix) * wave)
            }
        }

        let restEnd = exitT + gather + 0.18
        let fade = t > restEnd
            ? 1 - KnotTimeline.smoothstep((t - restEnd) / 0.20)
            : 1
        return ExitState(
            u0: u0, q: q, width: KnotGeometry.threadWidth(q * u0),
            opacity: KnotGeometry.inkOpacity * fade)
    }

    /// Mid-write exit: the written part freezes at the stop and evaporates; nothing un-writes.
    static func midWriteHead(exitT: Double, kind: ComposerKnotKind) -> Double {
        guard kind == .voice else { return 0 }
        return KnotGeometry.penHead(progress: max(exitT, 0) / KnotTimeline.writeEnd)
    }
}
#endif
