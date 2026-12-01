import Foundation
import Testing

@testable import PaseoStore

/// The composer knot's event log: the exit linger must use the same elapsed-based, slot-scaled
/// duration the renderer draws with.
@Suite @MainActor
struct ComposerKnotSessionTests {
    @Test func exitRemainingScalesWithTheLaidOutSlot() {
        let session = ComposerKnotSession(kind: .voice)
        let start = 1_000.0
        session.begin(at: start)
        session.setLineLength(310)
        let exit = start + 9.6
        session.beginExit(at: exit)
        // 0.46 + 0.36·1 + 0.18 + 0.20 = 1.20 design seconds, times 310/263.
        let expected = 1.20 * (310 / 263)
        #expect(abs(session.exitRemaining(at: exit) - expected) < 1e-6)
        #expect(session.isExiting(at: exit))
        #expect(!session.isExiting(at: exit + expected))
    }

    @Test func midWriteExitEvaporatesInHalfASecond() {
        let session = ComposerKnotSession(kind: .voice)
        let start = 2_000.0
        session.begin(at: start)
        session.beginExit(at: start + 0.62)
        #expect(abs(session.exitRemaining(at: start + 0.62) - 0.50) < 1e-9)
    }

    @Test func narrowerSlotsKeepTheDesignedTiming() {
        let session = ComposerKnotSession(kind: .dictation)
        session.setLineLength(163)
        #expect(session.motionScale == 1)
        session.setLineLength(700)
        #expect(abs(session.motionScale - 700.0 / 263.0) < 1e-9)
    }
}
