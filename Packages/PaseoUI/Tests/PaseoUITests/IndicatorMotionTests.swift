import Foundation
import Testing

@testable import PaseoUI

/// The indicator hold clock and the phases drawn from it, ported from upstream
/// `indicator-motion/clock.ts` and `step-ticker.ts`.
@Suite struct IndicatorMotionTests {
    private static let zero = Date(timeIntervalSinceReferenceDate: 0)
    private static let stepSeconds = 1.0 / 60.0

    @Test func holdsThroughAnObscuredIntervalAndCountsOnFromIt() {
        var clock = IndicatorHoldClock()
        clock.setRunning(true, at: Self.zero)
        #expect(abs(clock.elapsed(at: Self.zero.addingTimeInterval(0.4)) - 0.4) < 1e-9)

        clock.setRunning(false, at: Self.zero.addingTimeInterval(0.4))
        // The whole obscured interval changes nothing.
        #expect(abs(clock.elapsed(at: Self.zero.addingTimeInterval(10)) - 0.4) < 1e-9)

        clock.setRunning(true, at: Self.zero.addingTimeInterval(10))
        #expect(abs(clock.elapsed(at: Self.zero.addingTimeInterval(10.4)) - 0.8) < 1e-9)
    }

    @Test func startingAnAlreadyRunningClockKeepsItsRun() {
        var clock = IndicatorHoldClock()
        clock.setRunning(true, at: Self.zero)
        clock.setRunning(true, at: Self.zero.addingTimeInterval(1))
        #expect(abs(clock.elapsed(at: Self.zero.addingTimeInterval(2)) - 2) < 1e-9)
    }

    @Test func stoppingAHeldClockChangesNothing() {
        var clock = IndicatorHoldClock(held: 3)
        clock.setRunning(false, at: Self.zero)
        #expect(abs(clock.elapsed(at: Self.zero.addingTimeInterval(4)) - 3) < 1e-9)
    }

    @Test func dotOpacityDoesNotJumpAcrossADrawerMotion() {
        let normal = Self.maxPulseStep(visibility: { _ in true })
        // Hidden for the drawer's slide; the dot must keep the opacity it last showed.
        let acrossDrawer = Self.maxPulseStep(visibility: { index in
            !(index >= 30 && index < 55)
        })
        #expect(acrossDrawer <= normal + 0.02)
        #expect(acrossDrawer < 0.05)
    }

    private static func maxPulseStep(visibility: (Int) -> Bool) -> Double {
        var clock = IndicatorHoldClock()
        var last = 1.0
        var maximum = 0.0
        for index in 0...180 {
            let date = zero.addingTimeInterval(Double(index) * stepSeconds)
            clock.setRunning(visibility(index), at: date)
            let value = StatusDot.pulseOpacity(elapsed: clock.elapsed(at: date))
            maximum = max(maximum, abs(value - last))
            last = value
        }
        return maximum
    }

    @Test func sweepPhaseContinuesFromWhereItStopped() {
        // One step of the band's stepped sweep. A held clock must not move it by more than that
        // between two drawn frames.
        let active = ClaudeMotion.statusPeriod * (2.0 / 3.0)
        let oneStep = active / Double(ClaudeMotion.sweepSteps)
        var clock = IndicatorHoldClock(held: ClaudeMotion.sweepDelay + 0.5)
        clock.setRunning(true, at: Self.zero)
        var previous: Double?
        var maximum = 0.0
        for index in 0...180 {
            let date = Self.zero.addingTimeInterval(Double(index) * Self.stepSeconds)
            clock.setRunning(!(index >= 30 && index < 55), at: date)
            guard let phase = ClaudeSweep.phase(elapsed: clock.elapsed(at: date)) else {
                previous = nil
                continue
            }
            if let previous {
                maximum = max(maximum, abs(phase - previous))
            }
            previous = phase
        }
        #expect(maximum <= oneStep + 1e-9)
    }

    @Test func loaderPhaseUsesTheHeldClock() {
        var clock = IndicatorHoldClock(held: 2)
        clock.setRunning(true, at: Self.zero)
        clock.setRunning(false, at: Self.zero.addingTimeInterval(3))
        #expect(abs(clock.elapsed(at: Self.zero.addingTimeInterval(30)) - 5) < 1e-9)
        clock.setRunning(true, at: Self.zero.addingTimeInterval(30))
        #expect(abs(clock.elapsed(at: Self.zero.addingTimeInterval(31)) - 6) < 1e-9)
    }
}
