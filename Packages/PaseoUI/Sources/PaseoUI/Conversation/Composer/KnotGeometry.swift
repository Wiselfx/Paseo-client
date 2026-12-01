#if canImport(UIKit)
import CoreGraphics
import Foundation
import PaseoStore

/// The "Letting Go" geometry: the 257-point Paseo mark in point space, the matched-collection
/// unknot, the live string and the release wave. Everything is a pure function of its arguments;
/// the renderer writes into a caller-owned 257-point buffer so a frame does not allocate.
///
/// Point space has its origin at the slot's centre and y down. `mark` is the same ink-centred
/// mark the butterfly loader leaves on screen: `M0_i = K·(p_i − inkBoxCentre)`.
enum KnotGeometry {
    static let count = 257
    static let segments = 256.0

    /// The mark's ink height in the composer row (pt).
    static let markHeight = 28.0
    private static let inkHeight = 534.8
    /// pt per path unit.
    static let scale = markHeight / inkHeight
    /// The mark's stroke width (round caps), and the live string's.
    static let markWidth = 50.5 * scale
    static let lineWidth = 1.65
    /// The one ink opacity, varied only by this and the end fade.
    static let inkOpacity = 0.85
    /// Air beyond each round cap; the line is `slot − 10` long.
    static let lineMargin = 5.0

    static let fold = 0.09
    static let gripLift = 3.2
    static let liftKnot = 0.35
    static let handSettle = 0.32
    static let handArc = 0.60
    static let knotGate = (start: 0.05, end: 0.27)
    static let resolve = (start: 0.72, end: 1.00)

    /// The ink box's centre in the logo's 700 × 700 path space.
    private static let inkCentre = CGPoint(x: 366.2, y: 351.1)

    static func lineLength(slotWidth: Double) -> Double {
        max(slotWidth - 2 * lineMargin, 1)
    }

    /// The mark in point space, y down, origin at the ink box's centre.
    static let mark: [CGPoint] = ButterflyCenterline.points.map { point in
        CGPoint(
            x: (Double(point.x) - Double(inkCentre.x)) * scale,
            y: (Double(point.y) - Double(inkCentre.y)) * scale)
    }

    static let s: [Double] = (0..<count).map { Double($0) / segments }

    static let dEnd: [Double] = s.map { min($0, 1 - $0) }

    static let markMean: (x: Double, y: Double) = {
        var x = 0.0
        var y = 0.0
        for point in mark {
            x += Double(point.x)
            y += Double(point.y)
        }
        return (x / Double(count), y / Double(count))
    }()

    /// The direction that eases the buried `s = 0` end out of the body.
    static let gripDirection: (x: Double, y: Double) = {
        let dx = Double(mark[0].x) - Double(mark[1].x)
        let dy = Double(mark[0].y) - Double(mark[1].y)
        let length = (dx * dx + dy * dy).squareRoot()
        return (dx / length, dy / length)
    }()

    // MARK: Easing

    static func smoothstep(_ x: Double) -> Double {
        let c = min(max(x, 0), 1)
        return c * c * (3 - 2 * c)
    }

    static func smootherstep(_ x: Double) -> Double {
        let c = min(max(x, 0), 1)
        return c * c * c * (c * (c * 6 - 15) + 10)
    }

    // MARK: Hands

    static func hands(
        u: Double, lineLength L: Double, grip: Double
    ) -> (left: (x: Double, y: Double), right: (x: Double, y: Double)) {
        let q = KnotTimeline.envFlat(
            u, KnotTimeline.pullEaseA, KnotTimeline.pullEaseB)
        let startLeft = (
            x: Double(mark[0].x) + gripDirection.x * gripLift * grip,
            y: Double(mark[0].y) + gripDirection.y * gripLift * grip)
        let startRight = (x: Double(mark[count - 1].x), y: Double(mark[count - 1].y))
        let leftX = startLeft.x + (-0.5 * L - startLeft.x) * q
        let rightX = startRight.x + (0.5 * L - startRight.x) * q
        let settle = smootherstep(u / handSettle)
        let arc = handArc * sin(.pi * q)
        let left = (x: leftX, y: startLeft.y * (1 - settle) - arc)
        let right = (x: rightX, y: startRight.y * (1 - settle) - arc)
        return (left, right)
    }

    // MARK: Collection

    /// `e[i] = 1` where the hand has drawn the material out, 0 in the remaining knot.
    static func collected(
        u: Double, lineLength L: Double, grip: Double
    ) -> [Double] {
        var out = [Double](repeating: 0, count: count)
        collected(u: u, lineLength: L, grip: grip, into: &out)
        return out
    }

    static func collected(
        u: Double, lineLength L: Double, grip: Double, into out: inout [Double]
    ) {
        let clamped = min(max(u, 0), 1)
        let (left, right) = hands(u: clamped, lineLength: L, grip: grip)
        let fLeft = max(0, -left.x) / L
        let fRight = max(0, right.x) / L
        let front = (fLeft + fRight) / 2
        let gate = smoothstep(clamped / 0.012)
        for index in 0..<count {
            out[index] = smoothstep((front - dEnd[index]) / fold) * gate
        }
    }

    // MARK: The mark at pull progress u

    /// Writes the 257 model-space points of the matched-collection pull at `u`.
    static func unknot(
        u: Double, lineLength L: Double, grip: Double, into output: inout [CGPoint]
    ) {
        let clamped = min(max(u, 0), 1)
        let (left, right) = hands(u: clamped, lineLength: L, grip: grip)
        let fLeft = max(0, -left.x) / L
        let fRight = max(0, right.x) / L
        let front = (fLeft + fRight) / 2
        let gate = smoothstep(clamped / 0.012)
        let fLeftSafe = max(fLeft, 1e-3)
        let fRightSafe = max(fRight, 1e-3)
        let lift = liftKnot > 0 && clamped > 0.2
            ? liftKnot * smootherstep((clamped - 0.2) / 0.5)
            : 0
        let gripFalloff = 1.0 / 8.0
        let knotWeight = smoothstep(
            (clamped - Self.knotGate.start) / (Self.knotGate.end - Self.knotGate.start))
        let pin = 1 - smoothstep(clamped / 0.06)

        func collectedWeight(_ index: Int) -> Double {
            smoothstep((front - dEnd[index]) / fold) * gate
        }

        var meanX = 0.0
        var meanY = 0.0
        for index in 0..<count {
            let arc = s[index]
            let e = collectedWeight(index)
            let xTarget = arc < 0.5
                ? left.x + arc * L
                : right.x - (1 - arc) * L
            let yTarget = arc < 0.5
                ? left.y * min(max(1 - arc / fLeftSafe, 0), 1)
                : right.y * min(max(1 - (1 - arc) / fRightSafe, 0), 1)

            var markX = Double(mark[index].x)
            var markY = Double(mark[index].y)
            if grip > 0 {
                let fall = max(0, 1 - Double(index) * gripFalloff)
                markX += gripDirection.x * gripLift * grip * fall
                markY += gripDirection.y * gripLift * grip * fall
            }
            if lift > 0 {
                markY *= 1 - lift
            }

            let x = (1 - e) * markX + e * xTarget
            let y = (1 - e) * markY + e * yTarget
            output[index] = CGPoint(x: CGFloat(x), y: CGFloat(y))
            meanX += x
            meanY += y
        }

        // Point centroid pin: the designed ink offset at rest, zero from u = 0.06.
        meanX /= Double(count)
        meanY /= Double(count)
        let offsetX = markMean.x * pin
        let offsetY = markMean.y * pin
        for index in 0..<count {
            output[index].x += CGFloat(offsetX - meanX)
            output[index].y += CGFloat(offsetY - meanY)
        }

        // Knot re-centring: full on the knot, zero on the collected strand.
        var denominator = 0.0
        var knotX = 0.0
        var knotY = 0.0
        for index in 0..<count {
            let w = (1 - collectedWeight(index)) * knotWeight
            denominator += w * w
            knotX += w * Double(output[index].x)
            knotY += w * Double(output[index].y)
        }
        if denominator > 1e-9 {
            knotX /= denominator
            knotY /= denominator
            for index in 0..<count {
                let w = (1 - collectedWeight(index)) * knotWeight
                output[index].x -= CGFloat(w * knotX)
                output[index].y -= CGFloat(w * knotY)
            }
        }

        // The last curl relaxes onto the exact line over [0.72, 1.0].
        if clamped > resolve.start {
            let b = smootherstep((clamped - resolve.start) / (resolve.end - resolve.start))
            for index in 0..<count {
                let lineX = (s[index] - 0.5) * L
                output[index].x = CGFloat(
                    Double(output[index].x) * (1 - b) + lineX * b)
                output[index].y = CGFloat(Double(output[index].y) * (1 - b))
            }
        }
    }

    static func unknot(u: Double, lineLength L: Double, grip: Double) -> [CGPoint] {
        var points = [CGPoint](repeating: .zero, count: count)
        unknot(u: u, lineLength: L, grip: grip, into: &points)
        return points
    }

    static func linePoints(lineLength L: Double, into output: inout [CGPoint]) {
        for index in 0..<count {
            output[index] = CGPoint(x: CGFloat((s[index] - 0.5) * L), y: 0)
        }
    }

    static func linePoints(lineLength L: Double) -> [CGPoint] {
        var points = [CGPoint](repeating: .zero, count: count)
        linePoints(lineLength: L, into: &points)
        return points
    }

    static func threadWidth(_ u: Double) -> Double {
        markWidth + (lineWidth - markWidth) * smootherstep(u)
    }

    // MARK: Release wave

    static func releaseOffset(t: Double, kind: ComposerKnotKind, u: Double, index: Int) -> Double {
        let alpha = KnotTimeline.releaseAlpha(t: t, u: u, kind: kind)
        guard alpha > 0.001 else { return 0 }
        let start = KnotTimeline.releaseWindow(kind: kind).start
        let arc = s[index]
        return 3.0 * alpha * sin(2 * .pi * (1.20 * arc - 0.70 * (t - start))) * envelope(arc)
    }

    // MARK: Live string

    static func envelope(_ s: Double) -> Double {
        let clamped = min(max(s, 0), 1)
        return sin(.pi * clamped) * sin(.pi * clamped)
    }

    static func endFade(_ s: Double) -> Double {
        smoothstep(s / 0.16) * smoothstep((1 - s) / 0.16)
    }

    static let waveK = [1.65, 2.55, 3.45]
    static let waveF = [0.34, 0.55, 0.70]
    static let wavePhase = [0.0, 1.90, 4.30]
    static let waveAmplitude = [4.2, 2.4, 1.5]

    /// The three-sine live displacement (plus the idle breath) for one arc position.
    static func waveOffset(s: Double, t: Double, level: Double, assistant: Bool) -> Double {
        let env = envelope(s)
        let k = assistant ? 0.82 : 1.0
        let f = assistant ? 0.70 : 1.0
        let gain = assistant ? 0.62 : 1.0
        var y = 0.0
        for j in 0..<3 {
            y += waveAmplitude[j] * gain * level
                * sin(2 * .pi * (waveK[j] * k * s - waveF[j] * f * t) + wavePhase[j])
        }
        y *= env
        let idle = 0.55 * env * sin(2 * .pi * (0.9 * s - 0.12 * t))
        return y + idle
    }

    // MARK: The Pen of Light

    /// The loader's hand-speed table: arc fraction at `64 · progress`.
    static func penHead(progress: Double) -> Double {
        let table = ButterflyPenLight.speedTable
        let x = min(max(progress, 0), 1) * Double(table.count - 1)
        let index = min(Int(x), table.count - 2)
        let remainder = x - Double(index)
        return table[index] + (table[index + 1] - table[index]) * remainder
    }
}
#endif
