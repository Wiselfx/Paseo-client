import Foundation

/// How long an indicator has run, stopping while nobody can see it.
///
/// Ported from upstream `indicator-motion/clock.ts` (+ `step-ticker.ts`). A running indicator in a
/// panel that is not showing must not draw its resting frame and then jump when the panel appears:
/// a phone's sidebar slides into view before its panel counts as showing, and that signal changes
/// only when the slide settles. The clock therefore keeps the time it has run while held and counts
/// on from it when it runs again — it is never reset and never jumps to wall-clock time.
///
/// Pure and value-typed, so the hold across an obscured interval is unit-tested directly.
struct IndicatorHoldClock: Equatable, Sendable {
    /// Active time accumulated before the current run.
    private var held: TimeInterval
    /// When the current run started; nil while held.
    private var runningSince: Date?

    init(held: TimeInterval = 0) {
        self.held = max(0, held)
    }

    var isRunning: Bool { runningSince != nil }

    /// Start or stop counting. Idempotent: starting an already-running clock keeps its current run,
    /// and stopping a held clock changes nothing.
    mutating func setRunning(_ running: Bool, at date: Date) {
        if running {
            if runningSince == nil { runningSince = date }
        } else if let start = runningSince {
            held += max(0, date.timeIntervalSince(start))
            runningSince = nil
        }
    }

    /// Active time at `date`, frozen while held.
    func elapsed(at date: Date) -> TimeInterval {
        guard let runningSince else { return held }
        return held + max(0, date.timeIntervalSince(runningSince))
    }
}
