#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// "Letting Go" v3.1: the Pen of Light writes the Paseo mark, two fingertip lights draw its ends
/// apart until the mark becomes one taut string, the last curl slips free as a single soft wave,
/// and that string breathes with the voice. One `Canvas` under a `TimelineView`, exactly like
/// `ButterflyLoader`: each tick redraws the canvas alone, and the drawing is a pure function of
/// the session's event log and time.
///
/// The slot width is whatever the composer lays out; `L = width − 10` (5 pt per side: cap + air),
/// so the same motion works on a 393 pt phone, an iPad and either rotation.
struct ComposerKnot: View {
    let session: ComposerKnotSession
    /// The mic level ring (already eased by `AudioLevelMeter` on the audio thread).
    let level: LiveWaveformBuffer
    /// The assistant playback level ring. Nil where only the user speaks.
    var assistantLevel: LiveWaveformBuffer?
    /// VoiceOver: the canvas is decoration; this one element carries the phase.
    var accessibilityValue: String = ""
    var accessibilityLabel: String = "Voice level"
    /// Harness seams: a fixed wall-clock instant (freezes the timeline), a forced active state,
    /// and a forced Reduce Motion state (the environment key is read-only, so it cannot be
    /// injected through `.environment`).
    var timeOverride: TimeInterval?
    var overridesActive: Bool?
    var reduceMotionOverride: Bool?

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.isSurfaceObscured) private var isSurfaceObscured
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @State private var scratch = KnotScratch()
    /// Set once the exit gather, rest and fade have finished, so a dictation overlay that stays
    /// up for the daemon's final transcript does not keep drawing an invisible frame at 120 Hz.
    @State private var exitFinished = false

    var body: some View {
        TimelineView(
            .animation(
                minimumInterval: reduceMotion ? 1.0 / 30 : nil,
                paused: paused)
        ) { context in
            let now = timeOverride ?? context.date.timeIntervalSince1970
            let clock = KnotClock(
                kind: session.kind,
                startedAt: session.startedAt,
                readyAt: session.readyAt,
                exitAt: session.exitAt,
                mutedAt: session.mutedAt,
                isMuted: session.isMuted,
                now: now)
            Canvas { canvas, size in
                Self.draw(
                    canvas, size: size, clock: clock, scratch: scratch,
                    userLevel: level, assistantLevel: assistantLevel,
                    dark: colorScheme == .dark, reduceMotion: reduceMotion)
                ComposerKnotProbe.emit(at: now)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: ComposerMetrics.hitSize)
        // The slot's real laid-out width is what the motion must fit; report it once (and on any
        // resize) so the session's exit linger uses the same time base as the drawing.
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            session.setLineLength(KnotGeometry.lineLength(slotWidth: Double(width)))
        }
        .task(id: session.exitAt) {
            exitFinished = false
            guard let exitAt = session.exitAt, let startedAt = session.startedAt else { return }
            let designExit = (exitAt - startedAt) / session.motionScale
            let duration = KnotTimeline.exitDuration(exitT: designExit, kind: session.kind)
                * session.motionScale
            let delay = max(0, exitAt + duration + 0.05 - Date.now.timeIntervalSince1970)
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            exitFinished = true
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityHidden(accessibilityValue.isEmpty)
    }

    private var reduceMotion: Bool {
        reduceMotionOverride ?? systemReduceMotion
    }

    private var paused: Bool {
        if timeOverride != nil { return true }
        if let overridesActive { return !overridesActive }
        if exitFinished { return true }
        return isSurfaceObscured || scenePhase != .active
    }

    // MARK: Frame dispatch

    private static func draw(
        _ canvas: GraphicsContext, size: CGSize, clock: KnotClock, scratch: KnotScratch,
        userLevel: LiveWaveformBuffer, assistantLevel: LiveWaveformBuffer?,
        dark: Bool, reduceMotion: Bool
    ) {
        guard let elapsed = clock.elapsed, elapsed >= 0,
            size.width >= 24, size.height >= 12
        else { return }
        let origin = CGPoint(x: size.width / 2, y: size.height / 2)
        let lineLength = KnotGeometry.lineLength(slotWidth: Double(size.width))
        // The timeline is in design seconds for the reference slot. Wider slots divide real time
        // by the motion scale so point speed stays inside the budget; level reads stay on the
        // epoch clock the audio rings are stamped with.
        guard let design = clock.designTimes(lineLength: lineLength) else { return }
        let t = design.now
        let ready = design.ready

        if let exitAt = clock.exitAt, clock.now >= exitAt {
            let exitT = design.exit ?? t
            drawExit(
                canvas, origin: origin, lineLength: lineLength, clock: clock, scratch: scratch,
                userLevel: userLevel, assistantLevel: assistantLevel,
                dark: dark, reduceMotion: reduceMotion, ready: ready, exitT: exitT,
                elapsedT: t, life: max(0, t - exitT), now: clock.now)
            return
        }
        if reduceMotion {
            drawReduceMotion(
                canvas, origin: origin, lineLength: lineLength, clock: clock, scratch: scratch,
                userLevel: userLevel, dark: dark, elapsed: t)
            return
        }
        if clock.kind == .voice, t < KnotTimeline.writeEnd {
            drawWrite(canvas, origin: origin, elapsed: t, dark: dark)
            return
        }
        drawPullOrLive(
            canvas, origin: origin, lineLength: lineLength, clock: clock, scratch: scratch,
            userLevel: userLevel, assistantLevel: assistantLevel,
            dark: dark, elapsed: t, ready: ready, now: clock.now)
    }

    // MARK: Entrance and live

    private static func drawPullOrLive(
        _ canvas: GraphicsContext, origin: CGPoint, lineLength L: Double, clock: KnotClock,
        scratch: KnotScratch, userLevel: LiveWaveformBuffer,
        assistantLevel: LiveWaveformBuffer?, dark: Bool, elapsed t: Double,
        ready: Double?, now: Double
    ) {
        let kind = clock.kind
        let introEnd = KnotTimeline.introEnd(kind: kind)
        // Late mic: the line is already formed and waits, breathing in opacity only.
        if t >= introEnd {
            let waiting = ready.map { $0 > t } ?? true
            if waiting {
                KnotGeometry.linePoints(lineLength: L, into: &scratch.points)
                let opacity = KnotTimeline.holdOpacity(t: t, kind: kind)
                stroke(
                    canvas, points: scratch.points, origin: origin,
                    width: KnotGeometry.lineWidth, opacity: opacity, dark: dark, glow: true)
                return
            }
        }

        let readyTime = ready ?? KnotTimeline.liveWindow(kind: kind).start
        let wave = KnotTimeline.liveProgress(t: t, ready: readyTime, kind: kind)
        if wave <= 0 {
            let state = KnotMotion.introPoints(
                kind: kind, t: t, lineLength: L, ready: readyTime, into: &scratch.points)
            stroke(
                canvas, points: scratch.points, origin: origin, width: state.width,
                opacity: muteOpacity(clock), dark: dark, glow: true)
        } else {
            let user = scratch.level(from: userLevel, at: now)
            let assistant = scratch.assistantLevel(from: assistantLevel, at: now)
            _ = KnotMotion.livePoints(
                kind: kind, t: t, lineLength: L, ready: readyTime,
                userLevel: user, assistantLevel: assistant, muted: clock.isMuted,
                into: &scratch.points)
            let opacity = muteOpacity(clock)
            // The reference rasteriser draws the gradient live stroke without the halo pass;
            // the glow belongs to the solid mark/pull/exit strokes only.
            stroke(
                canvas, points: scratch.points, origin: origin, width: KnotGeometry.lineWidth,
                opacity: opacity, dark: dark, glow: false, wave: wave, lineLength: L)
        }

        drawEmbers(
            canvas, origin: origin, clock: clock, dark: dark, elapsed: t,
            points: scratch.points)
    }

    // MARK: The write

    private static func drawWrite(
        _ canvas: GraphicsContext, origin: CGPoint, elapsed t: Double, dark: Bool
    ) {
        let progress = min(max(t / KnotTimeline.writeEnd, 0), 1)
        let head = KnotGeometry.penHead(progress: progress)
        let onset = KnotGeometry.smoothstep(t / 0.10)
        let base = trimPath(KnotGeometry.mark, from: 0, to: head, origin: origin)
        strokePath(
            canvas, path: base, width: KnotGeometry.markWidth,
            opacity: KnotGeometry.inkOpacity * onset, dark: dark, glow: true)

        // The afterglow: ten nested strokes, each lagging the head and melting in order.
        let layers = 10
        let afterglow = 0.26
        for layer in 1...layers {
            let lag = afterglow * (1 - (Double(layers - layer) / Double(layers)).squareRoot())
            let tail = KnotGeometry.penHead(
                progress: (t - lag) / KnotTimeline.writeEnd)
            guard head - tail > 1e-4 else { continue }
            let stretch = trimPath(KnotGeometry.mark, from: tail, to: head, origin: origin)
            canvas.stroke(
                stretch,
                with: .color(Palette.ink.opacity(onset / Double(layer))),
                style: StrokeStyle(
                    lineWidth: KnotGeometry.markWidth, lineCap: .round, lineJoin: .round))
        }

        let index = min(
            Int((head * Double(KnotGeometry.count - 1)).rounded()), KnotGeometry.count - 1)
        drawEmber(
            canvas, centre: canvasPoint(KnotGeometry.mark[index], origin: origin),
            diameter: 2.2, opacity: onset * 0.9, glow: dark)
    }

    // MARK: Embers

    private static func drawEmbers(
        _ canvas: GraphicsContext, origin: CGPoint, clock: KnotClock, dark: Bool,
        elapsed t: Double, points: [CGPoint]
    ) {
        let kind = clock.kind
        if kind == .voice, t < KnotTimeline.voiceGripStart {
            let cool = 1 - KnotGeometry.smoothstep(
                (t - KnotTimeline.writeEnd) / 0.34)
            if cool > 0.01 {
                drawEmber(
                    canvas,
                    centre: canvasPoint(
                        KnotGeometry.mark[KnotGeometry.count - 1], origin: origin),
                    diameter: 2.2, opacity: cool * 0.9, glow: dark)
            }
        }
        let gripStart = kind == .voice
            ? KnotTimeline.voiceGripStart : KnotTimeline.dictationGripStart
        var opacity = KnotGeometry.smoothstep((t - (gripStart - 0.04)) / 0.26)
        let releaseStart = KnotTimeline.releaseWindow(kind: kind).start
        if t > releaseStart {
            opacity *= 1 - KnotGeometry.smoothstep((t - releaseStart) / 0.34)
        }
        guard opacity > 0.01 else { return }
        let centres = KnotMotion.emberCentres(points, origin: origin)
        drawEmber(
            canvas, centre: centres.0, diameter: 2.4, opacity: opacity, glow: dark)
        drawEmber(
            canvas, centre: centres.1, diameter: 2.4, opacity: opacity, glow: dark)
    }

    private static func drawEmber(
        _ canvas: GraphicsContext, centre: CGPoint, diameter: Double,
        opacity: Double, glow: Bool
    ) {
        let radius = diameter / 2
        if glow {
            let halo = CGRect(
                x: centre.x - radius * 2, y: centre.y - radius * 2,
                width: radius * 4, height: radius * 4)
            canvas.fill(Path(ellipseIn: halo), with: .color(Palette.ink.opacity(opacity * 0.10)))
        }
        let dot = CGRect(
            x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2)
        canvas.fill(Path(ellipseIn: dot), with: .color(Palette.ink.opacity(opacity)))
    }

    private static func canvasPoint(_ point: CGPoint, origin: CGPoint) -> CGPoint {
        CGPoint(x: origin.x + point.x, y: origin.y + point.y)
    }

    // MARK: Exit

    private static func drawExit(
        _ canvas: GraphicsContext, origin: CGPoint, lineLength L: Double, clock: KnotClock,
        scratch: KnotScratch, userLevel: LiveWaveformBuffer,
        assistantLevel: LiveWaveformBuffer?, dark: Bool, reduceMotion: Bool,
        ready: Double?, exitT: Double, elapsedT: Double, life: Double, now: Double
    ) {
        let kind = clock.kind
        let readyDesign = ready ?? KnotTimeline.liveWindow(kind: kind).start
        // The exit is finished and invisible: skip the 257-point build. The TimelineView is
        // paused by then; this guards the frame that crosses the boundary.
        guard life <= KnotTimeline.exitDuration(exitT: exitT, kind: kind) else { return }
        let midWrite = kind == .voice && exitT < KnotTimeline.writeEnd
        if reduceMotion {
            if midWrite {
                // Reduce Motion only fades: freeze the part the pen had written.
                let head = KnotMotion.midWriteHead(exitT: exitT, kind: kind)
                let fade = 1 - KnotGeometry.smoothstep(life / 0.22)
                strokePath(
                    canvas,
                    path: trimPath(KnotGeometry.mark, from: 0, to: head, origin: origin),
                    width: KnotGeometry.markWidth,
                    opacity: KnotGeometry.inkOpacity * fade, dark: dark, glow: false)
                return
            }
            let state = KnotMotion.introPoints(
                kind: kind, t: exitT, lineLength: L, ready: readyDesign,
                into: &scratch.points)
            let fade = 1 - KnotGeometry.smoothstep(life / 0.22)
            stroke(
                canvas, points: scratch.points, origin: origin, width: state.width,
                opacity: KnotGeometry.inkOpacity * fade, dark: dark, glow: false)
            return
        }
        if midWrite {
            let head = KnotMotion.midWriteHead(exitT: exitT, kind: kind)
            let fade = 1 - KnotGeometry.smoothstep(life / 0.50)
            let frozen = trimPath(KnotGeometry.mark, from: 0, to: head, origin: origin)
            strokePath(
                canvas, path: frozen, width: KnotGeometry.markWidth,
                opacity: KnotGeometry.inkOpacity * fade, dark: dark, glow: true)
            let index = min(
                Int((head * Double(KnotGeometry.count - 1)).rounded()), KnotGeometry.count - 1)
            let ember = fade * (1 - KnotGeometry.smoothstep(life / 0.30))
            if ember > 0.01 {
                drawEmber(
                    canvas, centre: canvasPoint(KnotGeometry.mark[index], origin: origin),
                    diameter: 2.2, opacity: ember * 0.9, glow: dark)
            }
            return
        }

        let user = scratch.level(from: userLevel, at: now)
        let assistant = scratch.assistantLevel(from: assistantLevel, at: now)
        let state = KnotMotion.exitPoints(
            kind: kind, t: elapsedT, exitT: exitT, lineLength: L,
            ready: readyDesign,
            userLevel: user, assistantLevel: assistant, muted: clock.isMuted,
            into: &scratch.points, stamp: &scratch.stamp)
        stroke(
            canvas, points: scratch.points, origin: origin, width: state.width,
            opacity: state.opacity, dark: dark, glow: true)

        let gather = KnotTimeline.exitGatherDuration(exitT: exitT, kind: kind)
        let ember = KnotGeometry.smoothstep(life / 0.18)
            * KnotGeometry.smoothstep(min(1, state.q / 0.22))
            * (1 - KnotGeometry.smoothstep((life - (gather + 0.05)) / 0.30))
        if ember > 0.01 {
            let centres = KnotMotion.emberCentres(scratch.points, origin: origin)
            drawEmber(
                canvas, centre: centres.0, diameter: 2.4,
                opacity: ember * state.opacity, glow: dark)
            drawEmber(
                canvas, centre: centres.1, diameter: 2.4,
                opacity: ember * state.opacity, glow: dark)
        }
    }

    // MARK: Reduce Motion

    private static func drawReduceMotion(
        _ canvas: GraphicsContext, origin: CGPoint, lineLength L: Double, clock: KnotClock,
        scratch: KnotScratch, userLevel: LiveWaveformBuffer, dark: Bool, elapsed t: Double
    ) {
        let liveStart = KnotTimeline.liveWindow(kind: clock.kind).start
        if t < liveStart - 0.45 {
            let opacity = KnotGeometry.inkOpacity * KnotGeometry.smoothstep(t / 0.40)
            let path = Self.path(KnotGeometry.mark, origin: origin)
            strokePath(
                canvas, path: path, width: KnotGeometry.markWidth, opacity: opacity,
                dark: dark, glow: false)
            return
        }
        if t < liveStart {
            let a = KnotGeometry.smoothstep((t - (liveStart - 0.45)) / 0.45)
            let mark = Self.path(KnotGeometry.mark, origin: origin)
            strokePath(
                canvas, path: mark, width: KnotGeometry.markWidth,
                opacity: KnotGeometry.inkOpacity * (1 - a), dark: dark, glow: false)
            KnotGeometry.linePoints(lineLength: L, into: &scratch.points)
            stroke(
                canvas, points: scratch.points, origin: origin, width: KnotGeometry.lineWidth,
                opacity: KnotGeometry.inkOpacity * a, dark: dark, glow: false)
            return
        }
        let level = clock.isMuted ? 0 : scratch.level(from: userLevel, at: clock.now)
        let a = KnotGeometry.smoothstep((t - liveStart) / 0.35)
        let opacity = KnotGeometry.inkOpacity
            + (min(0.96, 0.55 + 0.40 * level) - KnotGeometry.inkOpacity) * a
        let width = KnotGeometry.lineWidth + 2.6 * level * a
        KnotGeometry.linePoints(lineLength: L, into: &scratch.points)
        stroke(
            canvas, points: scratch.points, origin: origin, width: width, opacity: opacity,
            dark: dark, glow: true)
    }

    // MARK: Strokes and paths

    private static func muteOpacity(_ clock: KnotClock) -> Double {
        guard let mutedAt = clock.mutedAt else { return KnotGeometry.inkOpacity }
        let progress = KnotGeometry.smoothstep((clock.now - mutedAt) / 0.35)
        return clock.isMuted
            ? KnotGeometry.inkOpacity - 0.55 * progress
            : 0.30 + 0.55 * progress
    }

    private static func stroke(
        _ canvas: GraphicsContext, points: [CGPoint], origin: CGPoint, width: Double,
        opacity: Double, dark: Bool, glow: Bool, wave: Double? = nil, lineLength: Double = 0
    ) {
        let path = Self.path(points, origin: origin)
        if let wave {
            let gradient = Gradient(stops: (0...8).map { step in
                let location = Double(step) / 8
                let alpha = (1 - wave) + wave * KnotGeometry.endFade(location)
                return Gradient.Stop(
                    color: Palette.ink.opacity(opacity * alpha),
                    location: CGFloat(location))
            })
            let shading = GraphicsContext.Shading.linearGradient(
                gradient,
                startPoint: CGPoint(x: origin.x - lineLength / 2, y: origin.y),
                endPoint: CGPoint(x: origin.x + lineLength / 2, y: origin.y))
            strokePath(
                canvas, path: path, width: width, opacity: opacity, dark: dark, glow: glow,
                shading: shading)
        } else {
            strokePath(
                canvas, path: path, width: width, opacity: opacity, dark: dark, glow: glow)
        }
    }

    private static func strokePath(
        _ canvas: GraphicsContext, path: Path, width: Double, opacity: Double, dark: Bool,
        glow: Bool, shading: GraphicsContext.Shading? = nil
    ) {
        if dark, glow {
            for (multiplier, share) in [(4.2, 0.022), (2.8, 0.030), (1.9, 0.038)] {
                canvas.stroke(
                    path,
                    with: .color(Palette.ink.opacity(opacity * share)),
                    style: StrokeStyle(
                        lineWidth: width * multiplier, lineCap: .round, lineJoin: .round))
            }
        }
        canvas.stroke(
            path, with: shading ?? .color(Palette.ink.opacity(opacity)),
            style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
    }

    private static func path(_ points: [CGPoint], origin: CGPoint) -> Path {
        var path = Path()
        guard let first = points.first else { return path }
        path.move(to: CGPoint(x: origin.x + first.x, y: origin.y + first.y))
        for point in points.dropFirst() {
            path.addLine(to: CGPoint(x: origin.x + point.x, y: origin.y + point.y))
        }
        return path
    }

    private static func trimPath(
        _ points: [CGPoint], from low: Double, to high: Double, origin: CGPoint
    ) -> Path {
        var path = Path()
        let last = Double(points.count - 1)
        let start = min(max(low, 0), 1) * last
        let end = min(max(high, 0), 1) * last
        guard end > start else {
            let p = interpolated(points, at: start)
            let canvasPoint = CGPoint(x: origin.x + p.x, y: origin.y + p.y)
            path.move(to: canvasPoint)
            path.addLine(to: CGPoint(x: canvasPoint.x + 0.01, y: canvasPoint.y))
            return path
        }
        let first = interpolated(points, at: start)
        path.move(to: CGPoint(x: origin.x + first.x, y: origin.y + first.y))
        let firstIndex = Int(start) + 1
        let lastIndex = Int(end)
        if firstIndex <= lastIndex {
            for index in firstIndex...lastIndex {
                let p = points[index]
                path.addLine(to: CGPoint(x: origin.x + p.x, y: origin.y + p.y))
            }
        }
        let final = interpolated(points, at: end)
        path.addLine(to: CGPoint(x: origin.x + final.x, y: origin.y + final.y))
        return path
    }

    private static func interpolated(_ points: [CGPoint], at position: Double) -> CGPoint {
        let last = Double(points.count - 1)
        let clamped = min(max(position, 0), last)
        let index = min(Int(clamped), points.count - 2)
        let fraction = clamped - Double(index)
        let a = points[index]
        let b = points[index + 1]
        return CGPoint(
            x: a.x + (b.x - a.x) * fraction, y: a.y + (b.y - a.y) * fraction)
    }
}
#endif
