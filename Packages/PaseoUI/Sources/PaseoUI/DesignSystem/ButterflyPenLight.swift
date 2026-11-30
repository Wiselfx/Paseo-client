#if canImport(UIKit)
import CoreGraphics
import Foundation

/// The loader's motion as pure functions of time ("The Pen of Light"): a point of light retraces
/// the butterfly as the single pen stroke it is, the ink glows behind it and cools back into a
/// faint ghost of the mark, the light dies at the hook's tip like an ember, and the mark rests
/// before the next pass. The mark itself never moves or changes shape; only the light does.
///
/// - The head moves like a hand: its speed follows the two-thirds power law of handwriting (slower
///   in the curl, faster on the open sweeps) inside a soft lift-off and a long settling arrival
///   (`speedTable`).
/// - The glow is an afterglow: twelve nested strokes ending at the head, each lagging it by
///   `lags[k]` and drawn at `1 / k`, so composited they step from solid ink at the head to nothing
///   `afterglow` seconds behind it.
/// - The first pass (`t < pass`) also reveals the ghost along the written path, so the mark is
///   written on screen; it is cycle 0 of the loop, so the hand-off has no seam.
/// - Everything is a function of the time since `origin`, so a pause resumes in phase.
enum ButterflyPenLight {
    /// One loop: a pass, the ember cooling, then rest.
    static let period: Double = 3.0
    /// One pass of the head, from the body to the hook's tip.
    static let pass: Double = 1.9
    /// How long the ink glows after the head has passed.
    static let afterglow: Double = 0.55
    /// Nested strokes that make up the afterglow.
    static let layers = 12
    /// The mark at rest, as a share of the ink.
    static let ghost: Double = 0.28
    /// The light fades in over this long at the start of each pass.
    static let onset: Double = 0.25
    /// The pen's width in path units: stroked with round caps it matches the outline.
    static let strokeWidth: CGFloat = 50.5
    /// The entrance's reveal mask, in path units: wide enough to cover every pixel of the outline.
    static let revealWidth: CGFloat = 72

    /// Arc fraction of the head at 64 even steps through a pass (pen-law speed under a
    /// raised-cosine lift-off over 22 % of the pass and a settle over the last 34 %).
    static let speedTable: [Double] = [
        0.0000, 0.0001, 0.0004, 0.0014, 0.0033, 0.0064, 0.0109, 0.0172, 0.0255, 0.0365,
        0.0504, 0.0676, 0.0877, 0.1103, 0.1350, 0.1616, 0.1897, 0.2188, 0.2475, 0.2756,
        0.3040, 0.3331, 0.3611, 0.3853, 0.4065, 0.4268, 0.4475, 0.4700, 0.4943, 0.5193,
        0.5444, 0.5704, 0.5969, 0.6217, 0.6440, 0.6645, 0.6840, 0.7030, 0.7220, 0.7411,
        0.7604, 0.7798, 0.7993, 0.8190, 0.8390, 0.8588, 0.8781, 0.8960, 0.9124, 0.9275,
        0.9412, 0.9533, 0.9637, 0.9723, 0.9793, 0.9849, 0.9894, 0.9929, 0.9955, 0.9974,
        0.9987, 0.9994, 0.9998, 1.0000, 1.0000,
    ]

    /// `lags[k]` is how far layer `k` trails the head, in seconds (`lags[0]` is 0). Even
    /// steps of the afterglow's square-law falloff.
    static let lags: [Double] = (0...layers).map { k in
        afterglow * (1 - (Double(layers - k) / Double(layers)).squareRoot())
    }

    static func smoothstep(_ e0: Double, _ e1: Double, _ x: Double) -> Double {
        let c = min(max((x - e0) / (e1 - e0), 0), 1)
        return c * c * (3 - 2 * c)
    }

    /// The head's arc fraction `tau` seconds into a pass (0 before it, 1 after it).
    static func head(at tau: Double) -> Double {
        let x = min(max(tau / pass, 0), 1) * Double(speedTable.count - 1)
        let i = min(Int(x), speedTable.count - 2)
        let r = x - Double(i)
        return speedTable[i] + (speedTable[i + 1] - speedTable[i]) * r
    }

    /// Time within the current loop.
    static func cycleTime(_ t: Double) -> Double {
        max(t, 0).truncatingRemainder(dividingBy: period)
    }

    /// The share of the outline revealed so far, during the entrance; nil once it is written.
    static func reveal(at t: Double) -> Double? {
        t < pass ? head(at: max(t, 0)) : nil
    }

    /// The light's own fade-in at the start of each pass.
    static func onsetOpacity(cycleTime u: Double) -> Double {
        smoothstep(0, onset, u)
    }

    /// Afterglow layer `k` (1…`layers`) at cycle time `u`: the stretch of the pen path it covers
    /// and its opacity, or nil when it has melted into the tip.
    static func layer(_ k: Int, cycleTime u: Double) -> (tail: Double, head: Double, opacity: Double)? {
        let fade = 1 - smoothstep(pass + lags[k - 1], pass + lags[k], u)
        guard fade > 0 else { return nil }
        return (head(at: u - lags[k]), head(at: u), fade / Double(k))
    }

    /// Reduce Motion: the outline alone, breathing slowly (fade in over 0.4 s, then 0.32…0.92
    /// over 3.6 s).
    static func breath(at t: Double) -> Double {
        smoothstep(0, 0.4, t) * (0.62 - 0.30 * cos(2 * .pi * max(t, 0) / 3.6))
    }
}
#endif
