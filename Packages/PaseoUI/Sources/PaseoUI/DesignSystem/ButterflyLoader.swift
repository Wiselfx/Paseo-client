#if canImport(UIKit)
import SwiftUI

/// The waiting line's loader: the Paseo butterfly written by a point of light that leaves a cooling
/// afterglow on a faint ghost of the mark (`ButterflyPenLight` has the motion and its numbers). It
/// is drawn in the logo's own ink, `Palette.ink`, varied only by opacity, in a fixed 18 × 18 box.
///
/// One `Canvas` under a `TimelineView` draws it at the display's rate, so each tick redraws that
/// canvas alone: no view body runs, the frame never changes, and the transcript cell is never
/// invalidated. The clock stops while the surface is covered or the app is not active, and the
/// drawing is a pure function of the time since `origin`, so it resumes in phase. Reduce Motion
/// draws the still outline, breathing slowly. It is decoration: the phrase beside it carries the
/// meaning.
struct ButterflyLoader: View {
    /// When the wait began (the turn's start). An older start joins the loop where it is instead
    /// of replaying the entrance, so a recycled cell does not write the mark again.
    var startedAt: Date? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSurfaceObscured) private var isSurfaceObscured
    @Environment(\.scenePhase) private var scenePhase
    /// Active-run time: it holds while the surface is covered, so the drawing resumes where it
    /// stopped instead of jumping to wall-clock phase.
    @State private var clock: IndicatorHoldClock

    init(startedAt: Date? = nil) {
        self.startedAt = startedAt
        // An older turn joins the loop where it is instead of replaying the entrance. That join
        // offset is the clock's held time until the loader first runs.
        let joined = startedAt.map { max(0, Date.now.timeIntervalSince($0)) } ?? 0
        _clock = State(initialValue: IndicatorHoldClock(held: joined))
    }

    /// The box, in points.
    static let side: Double = 18
    /// The ink's height in the box: it leaves 0.75 pt above and below, and nothing ever moves, so
    /// nothing can clip.
    private static let inkHeight: Double = 16.5

    var body: some View {
        TimelineView(
            .animation(minimumInterval: reduceMotion ? 1.0 / 30 : nil, paused: paused)
        ) { context in
            Canvas { canvas, size in
                let t = clock.elapsed(at: context.date)
                if reduceMotion {
                    Self.drawBreath(canvas, in: size, t: t)
                } else {
                    Self.draw(canvas, in: size, t: t)
                }
            }
        }
        .onChange(of: paused, initial: true) { _, paused in
            clock.setRunning(!paused, at: .now)
        }
        .frame(width: Self.side, height: Self.side)
        .accessibilityHidden(true)
    }

    private var paused: Bool {
        isSurfaceObscured || scenePhase != .active
    }

    // MARK: Drawing

    private static let penStyle = StrokeStyle(
        lineWidth: ButterflyPenLight.strokeWidth, lineCap: .round, lineJoin: .round)
    private static let revealStyle = StrokeStyle(
        lineWidth: ButterflyPenLight.revealWidth, lineCap: .round, lineJoin: .round)

    /// Path space to the box: the ink's centre on the box's centre, scaled so the ink is
    /// `inkHeight` tall. Never rounded to pixels: sub-pixel placement is what makes the light glide.
    private static func place(_ context: inout GraphicsContext, in size: CGSize) {
        let box = PaseoButterflyPath.ink
        let scale = CGFloat(inkHeight) / box.height
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.scaleBy(x: scale, y: scale)
        context.translateBy(x: -box.midX, y: -box.midY)
    }

    private static func draw(_ canvas: GraphicsContext, in size: CGSize, t: Double) {
        var context = canvas
        place(&context, in: size)
        let motion = ButterflyPenLight.self

        // The ghost: the true outline, written along the pen path during the entrance.
        var ghost = context
        ghost.opacity = motion.ghost
        if let revealed = motion.reveal(at: t) {
            let mask = ButterflyCenterline.trim(0, revealed)
            ghost.clipToLayer { layer in
                layer.stroke(mask, with: .color(.black), style: revealStyle)
            }
        }
        ghost.fill(PaseoButterflyPath.outline, with: .color(Palette.ink), style: FillStyle(eoFill: true))

        // The light and its afterglow, composited in one layer that fades in with each pass.
        let u = motion.cycleTime(t)
        let onset = motion.onsetOpacity(cycleTime: u)
        guard onset > 0 else { return }
        var light = context
        light.opacity = onset
        light.drawLayer { layer in
            for k in 1...motion.layers {
                guard let stretch = motion.layer(k, cycleTime: u) else { continue }
                var glow = layer
                glow.opacity = stretch.opacity
                if stretch.head - stretch.tail >= 1.0 / 2048 {
                    glow.stroke(
                        ButterflyCenterline.trim(stretch.tail, stretch.head),
                        with: .color(Palette.ink), style: penStyle)
                } else {
                    // A zero-length stretch: the round-capped dot it would draw.
                    let centre = ButterflyCenterline.point(stretch.head)
                    let r = ButterflyPenLight.strokeWidth / 2
                    glow.fill(
                        Path(ellipseIn: CGRect(x: centre.x - r, y: centre.y - r, width: 2 * r, height: 2 * r)),
                        with: .color(Palette.ink))
                }
            }
        }
    }

    private static func drawBreath(_ canvas: GraphicsContext, in size: CGSize, t: Double) {
        var context = canvas
        place(&context, in: size)
        context.opacity = ButterflyPenLight.breath(at: t)
        context.fill(PaseoButterflyPath.outline, with: .color(Palette.ink), style: FillStyle(eoFill: true))
    }
}
#endif
