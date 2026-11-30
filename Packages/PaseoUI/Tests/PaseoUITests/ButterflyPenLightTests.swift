import CoreGraphics
import XCTest

@testable import PaseoUI

final class ButterflyPenLightTests: XCTestCase {
    private typealias Motion = ButterflyPenLight

    func testTheHeadRunsTheWholePenPathOnceAPassAndNeverGoesBack() {
        XCTAssertEqual(Motion.head(at: -1), 0)
        XCTAssertEqual(Motion.head(at: 0), 0)
        XCTAssertEqual(Motion.head(at: Motion.pass), 1, accuracy: 1e-9)
        XCTAssertEqual(Motion.head(at: Motion.period), 1, accuracy: 1e-9)
        var previous = 0.0
        for step in 0...600 {
            let s = Motion.head(at: Double(step) / 600 * Motion.pass)
            XCTAssertGreaterThanOrEqual(s, previous - 1e-12)
            previous = s
        }
    }

    func testTheHeadEasesInAndSettlesOut() {
        let frame = 1.0 / 60
        let start = Motion.head(at: frame) - Motion.head(at: 0)
        let middle = Motion.head(at: Motion.pass / 2 + frame) - Motion.head(at: Motion.pass / 2)
        let end = Motion.head(at: Motion.pass) - Motion.head(at: Motion.pass - frame)
        XCTAssertLessThan(start, middle / 20)
        XCTAssertLessThan(end, middle / 20)
    }

    func testLagsGrowToTheAfterglow() {
        XCTAssertEqual(Motion.lags.count, Motion.layers + 1)
        XCTAssertEqual(Motion.lags[0], 0)
        XCTAssertEqual(Motion.lags[Motion.layers], Motion.afterglow, accuracy: 1e-12)
        for k in 1...Motion.layers { XCTAssertGreaterThan(Motion.lags[k], Motion.lags[k - 1]) }
    }

    func testTheLightIsSolidAtTheHeadMidPass() {
        let layer = Motion.layer(1, cycleTime: Motion.pass / 2)
        XCTAssertEqual(layer?.opacity ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(layer?.head ?? 0, Motion.head(at: Motion.pass / 2), accuracy: 1e-12)
    }

    /// After the ember dies only the ghost is drawn, up to the loop point, and the next pass
    /// starts with the light faded out: both sides of the wrap are the ghost alone.
    func testTheLoopPointIsSeamless() {
        let emberGone = Motion.pass + Motion.afterglow
        var u = emberGone
        while u < Motion.period {
            for k in 1...Motion.layers { XCTAssertNil(Motion.layer(k, cycleTime: u), "layer \(k) at \(u)") }
            u += 0.01
        }
        XCTAssertEqual(Motion.onsetOpacity(cycleTime: 0), 0)
        XCTAssertEqual(Motion.cycleTime(Motion.period * 2 + 0.25), 0.25, accuracy: 1e-9)
    }

    func testTheEmberCoolsWithoutAJump() {
        // The light at the tip, summed over layers like source-over in one colour.
        func tipAlpha(_ u: Double) -> Double {
            var clear = 1.0
            for k in 1...Motion.layers {
                if let layer = Motion.layer(k, cycleTime: u) { clear *= 1 - layer.opacity }
            }
            return 1 - clear
        }
        var u = Motion.pass
        var previous = tipAlpha(u)
        while u < Motion.pass + Motion.afterglow + 0.05 {
            u += 1.0 / 60
            let next = tipAlpha(u)
            XCTAssertLessThan(abs(next - previous), 0.1, "step at \(u)")
            previous = next
        }
        XCTAssertEqual(previous, 0, accuracy: 1e-9)
    }

    func testTheEntranceRevealsAlongThePathThenStops() {
        XCTAssertEqual(Motion.reveal(at: 0), 0)
        XCTAssertEqual(Motion.reveal(at: Motion.pass / 2) ?? -1, Motion.head(at: Motion.pass / 2), accuracy: 1e-12)
        XCTAssertNil(Motion.reveal(at: Motion.pass))
        XCTAssertNil(Motion.reveal(at: 100))
    }

    func testReduceMotionBreathesInsideItsRange() {
        XCTAssertEqual(Motion.breath(at: 0), 0)
        for step in 0...400 {
            let opacity = Motion.breath(at: 0.4 + Double(step) * 0.02)
            XCTAssertGreaterThanOrEqual(opacity, 0.32 - 1e-9)
            XCTAssertLessThanOrEqual(opacity, 0.92 + 1e-9)
        }
    }

    func testTheCenterlineIsEvenlySpacedAndTrimsByLength() {
        let points = ButterflyCenterline.points
        XCTAssertEqual(points.count, 257)
        XCTAssertEqual(ButterflyCenterline.point(0), points[0])
        XCTAssertEqual(ButterflyCenterline.point(1).x, points[256].x, accuracy: 1e-9)
        XCTAssertEqual(ButterflyCenterline.point(1).y, points[256].y, accuracy: 1e-9)
        let gaps = zip(points, points.dropFirst()).map { hypot($1.x - $0.x, $1.y - $0.y) }
        let mean = gaps.reduce(0, +) / CGFloat(gaps.count)
        XCTAssertEqual(mean * 256, 2152, accuracy: 20)
        for gap in gaps { XCTAssertEqual(gap, mean, accuracy: mean * 0.15) }
        // Everything stays inside the logo's ink box.
        let ink = PaseoButterflyPath.ink.insetBy(dx: -30, dy: -30)
        for point in points { XCTAssertTrue(ink.contains(point), "\(point)") }
        XCTAssertFalse(ButterflyCenterline.trim(0.2, 0.4).isEmpty)
        XCTAssertEqual(ButterflyCenterline.trim(0.3, 0.3).boundingRect.width, 0, accuracy: 1e-9)
    }
}
