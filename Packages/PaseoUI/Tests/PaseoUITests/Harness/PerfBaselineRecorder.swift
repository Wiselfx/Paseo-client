import Foundation
import UIKit

@testable import PaseoUI

/// Accumulates the journeys measured by `PerfBaselineHarnessTests` in one process and rewrites the
/// combined report after each one. XCTest runs every selected method in one process, so a full-class
/// run leaves one `report.md` / `report.json` holding all journeys, while a single-method run leaves
/// just its own. Nothing here touches app behaviour.
@MainActor
final class PerfBaselineRecorder {
    static let shared = PerfBaselineRecorder()

    private(set) var journeys: [PerfJourneyReport] = []
    let outputDirectory: String
    private let device: String

    private init() {
        let environment = ProcessInfo.processInfo.environment
        outputDirectory =
            environment["HARNESS_OUT"] ?? environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("perf-baseline")
        let simulator = UIDevice.current
        device =
            "Simulator \(simulator.model), iOS \(simulator.systemVersion), window "
            + "\(Int(PerfHarness.screen.width))x\(Int(PerfHarness.screen.height)), dark trait, "
            + "Debug build (transcript-harness.yml uses -configuration Debug). Three repetitions per "
            + "journey in one process, one journey per test method; hitch counts are reported against "
            + "both the display link's budget and a fixed 16.67 ms budget. PaseoPerf enabled: "
            + "\(PaseoPerf.enabled)."
    }

    func add(_ journey: PerfJourneyReport) {
        journeys.append(journey)
        write()
    }

    func write() {
        do {
            try FileManager.default.createDirectory(
                atPath: outputDirectory, withIntermediateDirectories: true)
            try PerfReportWriter.write(journeys, device: device, directory: outputDirectory)
        } catch {
            print("perf baseline: could not write the report: \(error)")
        }
    }
}
