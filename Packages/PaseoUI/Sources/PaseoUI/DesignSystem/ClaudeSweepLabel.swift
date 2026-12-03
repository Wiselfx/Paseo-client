#if canImport(UIKit)
import SwiftUI

/// Words with the running band swept across them: the label is drawn once in its resting ink, and
/// only the masked copy above it follows the band's clock. `label` draws the glyphs in the ink it is
/// given, so both copies set the same.
struct ClaudeSweepLabel<Label: View>: View {
    var startedAt: Date
    var rest: Color
    var band: Color = Palette.ink
    @ViewBuilder var label: (Color) -> Label

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isSurfaceObscured) private var isSurfaceObscured
    @Environment(\.scenePhase) private var scenePhase
    /// Active-run time. It holds while the surface is covered, so the band keeps its place and
    /// continues from it when the panel appears.
    @State private var clock: IndicatorHoldClock

    init(
        startedAt: Date, rest: Color, band: Color = Palette.ink,
        @ViewBuilder label: @escaping (Color) -> Label
    ) {
        self.startedAt = startedAt
        self.rest = rest
        self.band = band
        self.label = label
        // Join an older run where it is instead of replaying the entrance from the top.
        _clock = State(
            initialValue: IndicatorHoldClock(
                held: max(0, Date.now.timeIntervalSince(startedAt))))
    }

    var body: some View {
        let paused = isSurfaceObscured || scenePhase != .active
        // The schedule and the phase read the same held clock: build the origin from the active
        // run time, so a resume after a hold continues both from where they stopped.
        let now = Date.now
        let schedule = ClaudeSweepSchedule(
            now: now, elapsed: clock.elapsed(at: now), paused: paused)
        label(rest).overlay(alignment: .leading) {
            if !reduceMotion {
                TimelineView(schedule) { context in
                    // A hair past the entry, so a step boundary never rounds back into the last step.
                    if let phase = ClaudeSweep.phase(
                        elapsed: clock.elapsed(at: context.date) + 0.001)
                    {
                        label(band).mask { ClaudeSweep.windowGradient(phase: phase) }
                    }
                }
                .onChange(of: paused, initial: true) { _, paused in
                    clock.setRunning(!paused, at: .now)
                }
                .onChange(of: startedAt) { _, _ in
                    // New wording starts a new pass.
                    clock = IndicatorHoldClock()
                    clock.setRunning(!paused, at: .now)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }
}
#endif
