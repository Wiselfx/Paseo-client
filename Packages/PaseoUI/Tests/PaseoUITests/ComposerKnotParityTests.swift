import CoreGraphics
import Foundation
import XCTest

@testable import PaseoUI
import PaseoStore

/// Measured parity and the spec's invariants. Golden points come from the Python reference
/// model (`Scripts/export-knot-golden.py`, `Fixtures/knot-golden.json`); the Swift model must
/// match them to 0.05 pt at every sampled time.
final class ComposerKnotParityTests: XCTestCase {
    private struct Golden: Decodable {
        struct Scenario: Decodable {
            let name: String
            let kind: String
            let L: Double
            let ready: Double
            let t0: Double
            let exitT: Double?
            let muted: Bool
            let levelUser: Double
            let levelAssistant: Double
            let samples: [Sample]
        }
        struct Sample: Decodable {
            let t: Double
            let u: Double
            let grip: Double
            let points: [[Double]]
        }
        let scenarios: [Scenario]
    }

    private static let voiceL = 263.0
    private static let dictationL = 163.0

    private func golden() throws -> Golden {
        let url = try XCTUnwrap(
            Bundle.module.url(forResource: "knot-golden", withExtension: "json"),
            "knot-golden.json is missing from the test bundle")
        return try JSONDecoder().decode(Golden.self, from: Data(contentsOf: url))
    }

    func testGoldenPointSets() throws {
        let golden = try golden()
        var worst = 0.0
        var worstWhere = ""
        for scenario in golden.scenarios {
            let kind: ComposerKnotKind = scenario.kind == "voice" ? .voice : .dictation
            var scenarioWorst = 0.0
            for sample in scenario.samples {
                // Exit samples record the frozen stop frame: their u/grip are those at exitT,
                // while the points are the gather at t.
                let clockTime = scenario.exitT ?? sample.t
                XCTAssertEqual(
                    KnotTimeline.pullProgress(clockTime, kind: kind), sample.u,
                    accuracy: 1e-9, "\(scenario.name) u at \(clockTime)")
                XCTAssertEqual(
                    KnotTimeline.gripProgress(clockTime, kind: kind), sample.grip,
                    accuracy: 1e-9, "\(scenario.name) grip at \(clockTime)")

                var points = [CGPoint](repeating: .zero, count: KnotGeometry.count)
                if let exitT = scenario.exitT {
                    var stamp = [CGPoint](repeating: .zero, count: KnotGeometry.count)
                    _ = KnotMotion.exitPoints(
                        kind: kind, t: sample.t, exitT: exitT, lineLength: scenario.L,
                        ready: scenario.ready, userLevel: scenario.levelUser,
                        assistantLevel: scenario.levelAssistant, muted: scenario.muted,
                        into: &points, stamp: &stamp)
                } else {
                    _ = KnotMotion.introPoints(
                        kind: kind, t: sample.t, lineLength: scenario.L,
                        ready: scenario.ready, into: &points)
                }
                XCTAssertEqual(
                    sample.points.count, KnotGeometry.count,
                    "\(scenario.name) at \(sample.t)")
                for index in 0..<KnotGeometry.count {
                    let expected = sample.points[index]
                    let dx = Double(points[index].x) - expected[0]
                    let dy = Double(points[index].y) - expected[1]
                    let error = (dx * dx + dy * dy).squareRoot()
                    if error > scenarioWorst { scenarioWorst = error }
                }
            }
            print("parity \(scenario.name): max point error \(scenarioWorst) pt")
            if scenarioWorst > worst {
                worst = scenarioWorst
                worstWhere = scenario.name
            }
        }
        XCTAssertLessThanOrEqual(worst, 0.05, "worst \(worstWhere): \(worst) pt")
    }

    func testMarkAtRestAndExactLine() {
        var points = [CGPoint](repeating: .zero, count: KnotGeometry.count)
        KnotGeometry.unknot(u: 0, lineLength: Self.voiceL, grip: 0, into: &points)
        for index in 0..<KnotGeometry.count {
            let mark = KnotGeometry.mark[index]
            XCTAssertEqual(Double(points[index].x), Double(mark.x), accuracy: 1e-12)
            XCTAssertEqual(Double(points[index].y), Double(mark.y), accuracy: 1e-12)
        }
        KnotGeometry.unknot(u: 1, lineLength: Self.voiceL, grip: 1, into: &points)
        for index in 0..<KnotGeometry.count {
            XCTAssertEqual(
                Double(points[index].x), (KnotGeometry.s[index] - 0.5) * Self.voiceL,
                accuracy: 1e-9)
            XCTAssertEqual(Double(points[index].y), 0, accuracy: 1e-9)
        }
    }

    func testLightsAreTheStringEnds() {
        var points = [CGPoint](repeating: .zero, count: KnotGeometry.count)
        _ = KnotMotion.introPoints(
            kind: .voice, t: 2.4, lineLength: Self.voiceL, ready: 2, into: &points)
        let centres = KnotMotion.lightCentres(points)
        XCTAssertEqual(centres.0, points[0])
        XCTAssertEqual(centres.1, points[KnotGeometry.count - 1])
        // The invariant's substance: the same array carries both, so the model distance is 0.
        XCTAssertEqual(
            hypot(
                Double(centres.0.x - points[0].x), Double(centres.0.y - points[0].y)), 0,
            accuracy: 0.01)
    }

    func testOutermostPointsTurnLessThanTwoDegreesOnceCollected() {
        for (kind, length) in [
            (ComposerKnotKind.voice, Self.voiceL),
            (.dictation, Self.dictationL),
        ] {
            var worst = 0.0
            var firstU: Double?
            var previous = [CGPoint](repeating: .zero, count: KnotGeometry.count)
            var current = [CGPoint](repeating: .zero, count: KnotGeometry.count)
            // The invariant is a 120 Hz frame budget: sample exactly at 1/120 s, like the
            // reference check, not on an arbitrary normalized grid.
            let start = KnotTimeline.pullStart(kind: kind)
            let end = KnotTimeline.pullEnd(kind: kind)
            var step = 0
            while true {
                let t = start + Double(step) / 120
                if t >= end { break }
                step += 1
                let u = KnotTimeline.pullProgress(t, kind: kind)
                let grip = KnotTimeline.gripProgress(t, kind: kind)
                if u >= 1 {
                    KnotGeometry.linePoints(lineLength: length, into: &current)
                } else {
                    KnotGeometry.unknot(u: u, lineLength: length, grip: grip, into: &current)
                }
                let collected = KnotGeometry.collected(u: u, lineLength: length, grip: grip)
                if (collected[0..<10].min() ?? 0) >= 0.99,
                    (collected[(KnotGeometry.count - 10)...].min() ?? 0) >= 0.99
                {
                    if firstU == nil { firstU = u }
                    worst = max(worst, Self.turning(current))
                }
                swap(&previous, &current)
            }
            print("turning \(kind): \(worst) deg from u=\(firstU ?? -1)")
            XCTAssertLessThanOrEqual(worst, 2.0)
        }
    }

    func testKnotCentroidStaysOnTheAxis() {
        for (kind, length) in [
            (ComposerKnotKind.voice, Self.voiceL),
            (.dictation, Self.dictationL),
        ] {
            var worst = 0.0
            var atU = 0.0
            var points = [CGPoint](repeating: .zero, count: KnotGeometry.count)
            for step in 0...600 {
                let u = 0.3 + 0.6 * Double(step) / 600
                let grip = KnotTimeline.gripProgress(
                    KnotTimeline.pullStart(kind: kind)
                        + (KnotTimeline.pullEnd(kind: kind) - KnotTimeline.pullStart(kind: kind)) * u,
                    kind: kind)
                let collected = KnotGeometry.collected(
                    u: u, lineLength: length, grip: grip)
                KnotGeometry.unknot(u: u, lineLength: length, grip: grip, into: &points)
                var weight = 0.0
                var x = 0.0
                var y = 0.0
                for index in 0..<KnotGeometry.count {
                    let w = 1 - collected[index]
                    weight += w
                    x += w * Double(points[index].x)
                    y += w * Double(points[index].y)
                }
                guard weight > 4 else { continue }
                let distance = (x * x + y * y).squareRoot() / weight
                if distance > worst {
                    worst = distance
                    atU = u
                }
            }
            print("knot centroid \(kind): \(worst) pt at u=\(atU)")
            XCTAssertLessThanOrEqual(worst, 0.35)
        }
    }

    func testLastCurlIsTheLineByTheEnd() {
        for (kind, length) in [
            (ComposerKnotKind.voice, Self.voiceL),
            (.dictation, Self.dictationL),
        ] {
            var points = [CGPoint](repeating: .zero, count: KnotGeometry.count)
            KnotGeometry.unknot(u: 0.95, lineLength: length, grip: 1, into: &points)
            var worst = 0.0
            for index in 0..<KnotGeometry.count {
                let lineX = (KnotGeometry.s[index] - 0.5) * length
                worst = max(
                    worst,
                    hypot(Double(points[index].x) - lineX, Double(points[index].y)))
            }
            print("remnant \(kind): \(worst) pt at u=0.95")
            XCTAssertLessThanOrEqual(worst, 0.5)
        }
    }

    func testPeakPointSpeedFitsTheBudget() {
        for (kind, length) in [
            (ComposerKnotKind.voice, Self.voiceL),
            (.dictation, Self.dictationL),
        ] {
            var points = [CGPoint](repeating: .zero, count: KnotGeometry.count)
            var previous = [CGPoint](repeating: .zero, count: KnotGeometry.count)
            var peak = 0.0
            let start = KnotTimeline.pullStart(kind: kind)
            let end = KnotTimeline.pullEnd(kind: kind)
            let frames = Int(((end - start) * 120).rounded())
            for step in 0...frames {
                let t = start + (end - start) * Double(step) / Double(frames)
                let u = KnotTimeline.pullProgress(t, kind: kind)
                let grip = KnotTimeline.gripProgress(t, kind: kind)
                if u >= 1 {
                    KnotGeometry.linePoints(lineLength: length, into: &points)
                } else {
                    KnotGeometry.unknot(u: u, lineLength: length, grip: grip, into: &points)
                }
                if step > 0 {
                    for index in 0..<KnotGeometry.count {
                        let dx = Double(points[index].x) - Double(previous[index].x)
                        let dy = Double(points[index].y) - Double(previous[index].y)
                        peak = max(peak, (dx * dx + dy * dy).squareRoot())
                    }
                }
                swap(&previous, &points)
            }
            print("pull speed \(kind): \(peak) pt/frame")
            XCTAssertLessThanOrEqual(peak, 2.0)
        }

        // Exit from live is the other ceiling in the spec (1.97 pt/frame).
        var points = [CGPoint](repeating: .zero, count: KnotGeometry.count)
        var stamp = [CGPoint](repeating: .zero, count: KnotGeometry.count)
        var previous = [CGPoint](repeating: .zero, count: KnotGeometry.count)
        let exitT = KnotTimeline.voicePullEnd
        var peak = 0.0
        for step in 0...144 {
            let t = exitT + Double(step) / 120
            _ = KnotMotion.exitPoints(
                kind: .voice, t: t, exitT: exitT, lineLength: Self.voiceL, ready: 2,
                userLevel: 0.6, assistantLevel: 0, muted: false,
                into: &points, stamp: &stamp)
            if step > 0 {
                for index in 0..<KnotGeometry.count {
                    let dx = Double(points[index].x) - Double(previous[index].x)
                    let dy = Double(points[index].y) - Double(previous[index].y)
                    peak = max(peak, (dx * dx + dy * dy).squareRoot())
                }
            }
            swap(&previous, &points)
        }
        print("exit speed voice: \(peak) pt/frame")
        XCTAssertLessThanOrEqual(peak, 2.0)
    }

    func testTheStringFitsTheRow() {
        for (kind, length) in [
            (ComposerKnotKind.voice, Self.voiceL),
            (.dictation, Self.dictationL),
        ] {
            var points = [CGPoint](repeating: .zero, count: KnotGeometry.count)
            let start = KnotTimeline.pullStart(kind: kind)
            let end = KnotTimeline.pullEnd(kind: kind)
            var worst = 0.0
            for step in 0...300 {
                let t = start + (end - start) * Double(step) / 300
                let u = KnotTimeline.pullProgress(t, kind: kind)
                let grip = KnotTimeline.gripProgress(t, kind: kind)
                if u >= 1 {
                    KnotGeometry.linePoints(lineLength: length, into: &points)
                } else {
                    KnotGeometry.unknot(u: u, lineLength: length, grip: grip, into: &points)
                }
                for point in points {
                    worst = max(
                        worst,
                        abs(Double(point.y)) + 0.5 * KnotGeometry.threadWidth(u))
                }
            }
            print("row fit \(kind): \(worst) pt")
            XCTAssertLessThanOrEqual(worst, 20)
        }
    }

    private static func turning(_ points: [CGPoint]) -> Double {
        var worst = 0.0
        for stretch in [Array(points.prefix(10)), Array(points.suffix(10).reversed())] {
            guard stretch.count > 2 else { continue }
            var vectors: [(Double, Double)] = []
            for index in 1..<stretch.count {
                let dx = Double(stretch[index].x) - Double(stretch[index - 1].x)
                let dy = Double(stretch[index].y) - Double(stretch[index - 1].y)
                let length = (dx * dx + dy * dy).squareRoot()
                vectors.append((dx / max(length, 1e-12), dy / max(length, 1e-12)))
            }
            for index in 1..<vectors.count {
                let dot = vectors[index - 1].0 * vectors[index].0
                    + vectors[index - 1].1 * vectors[index].1
                let angle = acos(min(max(dot, -1), 1)) * 180 / .pi
                worst = max(worst, angle)
            }
        }
        return worst
    }
}
