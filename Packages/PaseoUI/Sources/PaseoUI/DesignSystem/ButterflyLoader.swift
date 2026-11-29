#if canImport(UIKit)
import SwiftUI

/// The waiting line's loader: the Paseo butterfly with its wings folding softly about the hinge
/// of the stroke (`ButterflyFlap` has the motion and its numbers). It sits in the 18 × 18 box the
/// dots used (same 18 pt width, so the words keep their place; the row's 24 pt minimum height is
/// untouched) and is tinted `Palette.orange`, the colour the dots had.
///
/// One `Canvas` under a `TimelineView` draws it, so each tick redraws that canvas alone: no view
/// body runs, the frame never changes, and the transcript cell is never invalidated. The clock stops
/// while the surface is covered or the app is not active. Reduce Motion draws the open mark once.
/// It is decoration: the phrase beside it carries the meaning.
struct ButterflyLoader: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSurfaceObscured) private var isSurfaceObscured
    @Environment(\.scenePhase) private var scenePhase
    @State private var start = Date.now

    /// The box, in points.
    static let side: Double = 18
    /// The logo's square drawn at this side: the ink (about 75 % of it) leaves a point and a half
    /// round the box for the wings to fold and the mark to rise without clipping.
    private static let drawnSide: Double = 20
    /// Overlap of the two halves' clips across the hinge, in path units, so anti-aliasing leaves
    /// no hairline where they meet.
    private static let seam: Double = 1.5

    var body: some View {
        Group {
            if reduceMotion {
                Canvas { canvas, size in
                    Self.draw(canvas, in: size, pose: .open)
                }
            } else {
                // 30 Hz is plenty for a 1.6 s beat; the clock stops when nothing is looking.
                TimelineView(.animation(minimumInterval: 1.0 / 30, paused: paused)) { context in
                    Canvas { canvas, size in
                        let time = context.date.timeIntervalSince(start)
                        Self.draw(canvas, in: size, pose: ButterflyFlap.pose(at: time))
                    }
                }
            }
        }
        .frame(width: Self.side, height: Self.side)
        .accessibilityHidden(true)
    }

    private var paused: Bool {
        isSurfaceObscured || scenePhase != .active
    }

    // MARK: Drawing

    /// The hinge's unit direction and its normal pointing at the upper wing, in path space.
    private static let hinge: (along: CGVector, across: CGVector) = {
        let start = ButterflyFlap.hingeStart
        let end = ButterflyFlap.hingeEnd
        let length = hypot(end.x - start.x, end.y - start.y)
        let along = CGVector(dx: (end.x - start.x) / length, dy: (end.y - start.y) / length)
        // y grows downward: the perpendicular that points up and to the right.
        var across = CGVector(dx: -along.dy, dy: along.dx)
        if across.dy > 0 { across = CGVector(dx: -across.dx, dy: -across.dy) }
        return (along, across)
    }()

    /// The half plane on one side of the hinge, grown `seam` units over it.
    private static func halfPlane(sign: Double) -> Path {
        let origin = ButterflyFlap.hingeStart
        let reach = CGFloat(2 * PaseoButterflyPath.side)
        let direction = CGFloat(sign)
        let (along, across) = hinge
        func point(_ a: CGFloat, _ n: CGFloat) -> CGPoint {
            CGPoint(
                x: origin.x + along.dx * a + across.dx * n,
                y: origin.y + along.dy * a + across.dy * n)
        }
        let edge = CGFloat(-sign * seam)
        var path = Path()
        path.move(to: point(-reach, edge))
        path.addLine(to: point(reach, edge))
        path.addLine(to: point(reach, direction * reach))
        path.addLine(to: point(-reach, direction * reach))
        path.closeSubpath()
        return path
    }

    private static let upperClip = halfPlane(sign: 1)
    private static let lowerClip = halfPlane(sign: -1)

    /// Scales across the hinge by `scale`, about the hinge line, so its points stay put.
    private static func fold(_ scale: Double) -> CGAffineTransform {
        let origin = ButterflyFlap.hingeStart
        let n = hinge.across
        let k = CGFloat(scale - 1)
        let a: CGFloat = 1 + k * n.dx * n.dx
        let b: CGFloat = k * n.dx * n.dy
        let d: CGFloat = 1 + k * n.dy * n.dy
        return CGAffineTransform(
            a: a, b: b, c: b, d: d,
            tx: origin.x - (a * origin.x + b * origin.y),
            ty: origin.y - (b * origin.x + d * origin.y))
    }

    private static func draw(_ canvas: GraphicsContext, in size: CGSize, pose: ButterflyFlap.Pose) {
        let ink = PaseoButterflyPath.ink
        let scale = drawnSide / PaseoButterflyPath.side
        var context = canvas
        // The ink's centre goes to the box's centre, rising with the beat.
        context.translateBy(x: size.width / 2, y: size.height / 2 - pose.lift)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -ink.midX, y: -ink.midY)
        context.opacity = pose.opacity
        context.drawLayer { layer in
            for (clip, wing) in [(upperClip, pose.upper), (lowerClip, pose.lower)] {
                var half = layer
                half.clip(to: clip)
                half.concatenate(fold(wing))
                half.fill(
                    PaseoButterflyPath.outline, with: .color(Palette.orange),
                    style: FillStyle(eoFill: true))
            }
        }
    }
}
#endif
