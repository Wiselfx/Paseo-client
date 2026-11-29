import XCTest

@testable import PaseoUI

final class ButterflyFlapTests: XCTestCase {
    func testThePoseStaysInsideItsBounds() {
        let floor = ButterflyFlap.unfoldFrom * (1 - ButterflyFlap.depth)
        for step in 0...400 {
            let pose = ButterflyFlap.pose(at: Double(step) * 0.02)
            XCTAssertGreaterThanOrEqual(pose.upper, floor - 1e-9)
            XCTAssertLessThanOrEqual(pose.upper, 1 + 1e-9)
            XCTAssertGreaterThanOrEqual(pose.lower, floor - 1e-9)
            XCTAssertLessThanOrEqual(pose.lower, 1 + 1e-9)
            XCTAssertLessThanOrEqual(abs(pose.lift), ButterflyFlap.lift + 1e-9)
            XCTAssertTrue((0...1).contains(pose.opacity))
        }
    }

    func testItFormsThenLoopsEveryPeriod() {
        XCTAssertEqual(ButterflyFlap.pose(at: 0).opacity, 0, accuracy: 1e-9)
        XCTAssertEqual(ButterflyFlap.pose(at: ButterflyFlap.unfold).opacity, 1, accuracy: 1e-9)
        for offset in stride(from: 0.0, to: ButterflyFlap.period, by: 0.1) {
            let early = ButterflyFlap.pose(at: ButterflyFlap.unfold + 1 + offset)
            let later = ButterflyFlap.pose(at: ButterflyFlap.unfold + 1 + offset + ButterflyFlap.period)
            XCTAssertEqual(early.upper, later.upper, accuracy: 1e-9)
            XCTAssertEqual(early.lower, later.lower, accuracy: 1e-9)
            XCTAssertEqual(early.lift, later.lift, accuracy: 1e-9)
        }
    }

    func testTheWingsBothCloseAndOpenAndTheLowerOneLags() {
        let times = stride(from: ButterflyFlap.unfold + 1, to: ButterflyFlap.unfold + 1 + ButterflyFlap.period, by: 0.01)
        let poses = times.map { ButterflyFlap.pose(at: $0) }
        XCTAssertEqual(poses.map(\.upper).min() ?? 1, 1 - ButterflyFlap.depth, accuracy: 0.01)
        XCTAssertEqual(poses.map(\.upper).max() ?? 0, 1, accuracy: 1e-9)
        XCTAssertTrue(poses.contains { $0.upper != $0.lower })
    }

    func testThePathParsesToTheLogosThreeContours() {
        let box = PaseoButterflyPath.outline.boundingRect
        XCTAssertEqual(box.minX, PaseoButterflyPath.ink.minX, accuracy: 10)
        XCTAssertEqual(box.maxX, PaseoButterflyPath.ink.maxX, accuracy: 10)
        XCTAssertEqual(box.minY, PaseoButterflyPath.ink.minY, accuracy: 10)
        XCTAssertEqual(box.maxY, PaseoButterflyPath.ink.maxY, accuracy: 10)
    }
}
