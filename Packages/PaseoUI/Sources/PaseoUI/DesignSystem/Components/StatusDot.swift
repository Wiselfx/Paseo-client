#if canImport(UIKit)
import SwiftUI

/// The surface is not visible (a sheet covers it, the app is backgrounded): running pulses stop.
extension EnvironmentValues {
    /// What `isSurfaceObscured` reads outside the shell, where there are no surface flags.
    @Entry var surfaceObscuredFallback = false

    var isSurfaceObscured: Bool {
        get { surfaceFlags?.obscured ?? surfaceObscuredFallback }
        set { surfaceObscuredFallback = newValue }
    }
}

/// The one status dot: 8 pt, one meaning per color, one pulse.
struct StatusDot: View {
    enum State {
        case running
        case attention
        case failed
        case idle
        case unread
    }

    private let state: State

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSurfaceObscured) private var isSurfaceObscured
    /// Active-run time for the pulse. It holds while the surface is covered, so uncovering draws
    /// the same opacity the dot last showed instead of restarting at the top of the pulse.
    @State private var clock = IndicatorHoldClock()

    init(_ state: State) {
        self.state = state
    }

    /// A 2.4 s cosine needs far less than display rate; 15 Hz halves the main-thread body work
    /// of a sidebar with many running dots. The 8 pt mark moves at most ~0.057 opacity per step,
    /// which is below a visible pulse step for a dot this small.
    private static let pulseFrameInterval = 1.0 / 15.0

    var body: some View {
        let _ = PaseoPerf.body("StatusDot")
        let paused = !pulses || isSurfaceObscured || reduceMotion
        Group {
            if pulses, !paused {
                TimelineView(.animation(minimumInterval: Self.pulseFrameInterval)) { context in
                    mark.opacity(Self.pulseOpacity(elapsed: clock.elapsed(at: context.date)))
                }
            } else {
                // Anything that does not pulse — a static dot, Reduce Motion, or a covered
                // surface — draws a plain circle with no TimelineView behind it.
                mark.opacity(opacity(at: .now))
            }
        }
        .onChange(of: paused, initial: true) { _, paused in
            clock.setRunning(!paused, at: .now)
        }
    }

    /// The 8 pt mark. Kept as one small helper shared by the ticking and static branches.
    private var mark: some View {
        Circle()
            .fill(fill)
            .frame(width: 8, height: 8)
            .overlay {
                if case .idle = state {
                    Circle().strokeBorder(Palette.captionInk, lineWidth: 1)
                }
            }
            .accessibilityHidden(true)
    }

    /// The continuous loop the pulse needs: not under Reduce Motion, not while the surface is
    /// covered.
    private var pulses: Bool {
        guard case .running = state else { return false }
        return !reduceMotion
    }

    /// Upstream's `easeInOut` loop: 1.2 s from full to 35% and 1.2 s back, derived from the held
    /// clock rather than from an animation that restarts when visibility changes.
    nonisolated static func pulseOpacity(elapsed: TimeInterval) -> Double {
        0.675 + 0.325 * cos(2 * .pi * elapsed / 2.4)
    }

    private func opacity(at date: Date) -> Double {
        guard case .running = state, !reduceMotion else { return 1 }
        return Self.pulseOpacity(elapsed: clock.elapsed(at: date))
    }

    private var fill: Color {
        switch state {
        case .running: Palette.ink
        case .attention: Palette.orange
        case .failed: Palette.failureInk
        case .idle: .clear
        case .unread: Palette.unread
        }
    }
}

#Preview("Light") {
    HStack(spacing: Space.md) {
        StatusDot(.running)
        StatusDot(.attention)
        StatusDot(.failed)
        StatusDot(.idle)
        StatusDot(.unread)
        StatusDot(.running).environment(\.isSurfaceObscured, true)
    }
    .padding()
    .background(Palette.background)
    .preferredColorScheme(.light)
}

#Preview("Dark") {
    HStack(spacing: Space.md) {
        StatusDot(.running)
        StatusDot(.attention)
        StatusDot(.failed)
        StatusDot(.idle)
        StatusDot(.unread)
    }
    .padding()
    .background(Palette.background)
    .preferredColorScheme(.dark)
}
#endif
