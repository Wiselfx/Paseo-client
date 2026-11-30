import Foundation
import QuartzCore
import SwiftTerm
import UIKit
import XCTest

@testable import PaseoUI

/// Counts the frames the terminal presents. `TerminalView.onFramePresented` is a process-wide
/// hook that may run on a Metal thread, so the count is guarded.
private final class FrameCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var times: [CFTimeInterval] = []

    func record() {
        let now = CACurrentMediaTime()
        lock.lock()
        times.append(now)
        lock.unlock()
    }

    func reset() {
        lock.lock()
        times.removeAll()
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return times.count
    }

    var snapshot: [CFTimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return times
    }
}

/// Pins the refresh guarantees: a covered terminal draws nothing, uncovering it repaints without
/// any new output, an idle terminal presents nothing, and the app returning to the foreground
/// repaints. Also reports the frame cadence under a steady stream (the simulator caps the display
/// rate, so the cadence is a smoke number; 120 Hz is a device check).
@MainActor
final class TerminalRefreshHarnessTests: XCTestCase {
    private struct Step {
        let name: String
        let value: String
        let ok: Bool
    }

    private func wait(_ milliseconds: Int) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
    }

    func testRefreshGuarantees() async throws {
        let counter = FrameCounter()
        TerminalView.onFramePresented = { counter.record() }
        defer { TerminalView.onFramePresented = nil }

        let surface = PaseoTerminalSurface(frame: CGRect(x: 0, y: 0, width: 393, height: 600), font: PaseoTerminalFont.current())
        let delegate = HarnessTerminalDelegate()
        surface.terminalDelegate = delegate
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let controller = UIViewController()
        controller.view.addSubview(surface)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        try await wait(400)

        var steps: [Step] = []
        let rows = delegate.size?.rows ?? 30
        let metal = surface.isUsingMetalRenderer

        // 1. Visible: output reaches the screen.
        counter.reset()
        surface.feed(text: "visible line\r\n")
        try await wait(250)
        let visibleFrames = counter.count
        let visibleText = surface.visibleRowsText(0..<200).joined(separator: "\n")
        steps.append(Step(name: "output while visible presents a frame", value: "\(visibleFrames) frames", ok: visibleFrames >= 1))
        steps.append(Step(name: "the row holds the text", value: visibleText.contains("visible line") ? "yes" : "no", ok: visibleText.contains("visible line")))

        // 2. Idle: nothing is presented while nothing changes (a blinking cursor may add a few).
        try await wait(300)
        counter.reset()
        try await wait(1000)
        steps.append(Step(name: "an idle terminal presents next to no frames in 1 s", value: "\(counter.count) frames", ok: counter.count <= 5))

        // 3. Covered: parsing continues, drawing stops. A control run with the terminal showing
        // says how many frames the same output costs.
        counter.reset()
        for index in 0..<20 {
            surface.feed(text: "control \(index)\r\n")
            try await wait(15)
        }
        try await wait(250)
        let controlFrames = counter.count
        surface.setCovered(true)
        try await wait(100)
        counter.reset()
        for index in 0..<20 {
            surface.feed(text: "covered \(index)\r\n")
            try await wait(15)
        }
        try await wait(250)
        let coveredFrames = counter.count
        steps.append(Step(
            name: "a covered terminal presents (almost) no frames while output arrives",
            value: "\(coveredFrames) frames covered vs \(controlFrames) showing",
            ok: coveredFrames <= 2 && coveredFrames < controlFrames))
        let coveredText = surface.visibleRowsText(0..<200).joined(separator: "\n")
        steps.append(Step(name: "a covered terminal keeps parsing (state stays current)", value: coveredText.contains("covered 19") ? "yes" : "no", ok: coveredText.contains("covered 19")))

        // 4. Uncovering repaints with no new output.
        counter.reset()
        surface.setCovered(false)
        try await wait(300)
        steps.append(Step(name: "uncovering repaints without any new output", value: "\(counter.count) frames", ok: counter.count >= 1))

        // 5. An explicit repaint of an unchanged screen presents a frame.
        try await wait(300)
        counter.reset()
        surface.redrawNow()
        try await wait(300)
        steps.append(Step(name: "redrawNow repaints an unchanged screen", value: "\(counter.count) frames", ok: counter.count >= 1))

        // 6. The app returning to the foreground repaints.
        try await wait(300)
        counter.reset()
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        try await wait(300)
        steps.append(Step(name: "returning to the foreground repaints", value: "\(counter.count) frames", ok: counter.count >= 1))

        // 7. A covered terminal does not repaint on foreground.
        surface.setCovered(true)
        try await wait(200)
        counter.reset()
        NotificationCenter.default.post(name: UIApplication.willEnterForegroundNotification, object: nil)
        try await wait(300)
        steps.append(Step(name: "a covered terminal stays quiet on foreground", value: "\(counter.count) frames", ok: counter.count <= 2))
        surface.setCovered(false)
        try await wait(300)

        // 8. Cadence under a steady stream: 8 ms per chunk for 1.5 s.
        counter.reset()
        let start = CACurrentMediaTime()
        var index = 0
        while CACurrentMediaTime() - start < 1.5 {
            surface.feed(text: "stream \(index)\r\n")
            index += 1
            try await Task.sleep(for: .milliseconds(8))
        }
        try await wait(200)
        let times = counter.snapshot
        let gaps = zip(times.dropFirst(), times).map { ($0 - $1) * 1000 }.sorted()
        func percentile(_ p: Double) -> Double {
            guard !gaps.isEmpty else { return 0 }
            return gaps[min(gaps.count - 1, Int(Double(gaps.count) * p))]
        }
        let fps = Double(times.count) / 1.7
        steps.append(Step(
            name: "frames under a 125 chunks/s stream",
            value: String(format: "%d frames (%.0f fps), inter-frame p50 %.1f ms, p95 %.1f ms", times.count, fps, percentile(0.5), percentile(0.95)),
            ok: times.count >= 5))

        window.isHidden = true

        var report = "# Terminal refresh harness\n\n"
        report += "Renderer: \(metal ? "Metal" : "Core Graphics (no Metal device on this runner)"), grid \(delegate.size?.cols ?? 0)x\(rows), simulator display, no real ProMotion.\n\n"
        report += "| Check | Result | |\n|---|---|---|\n"
        for step in steps { report += "| \(step.name) | \(step.value) | \(step.ok ? "ok" : "FAILED") |\n" }
        print(report)
        try Self.write(report)
        let attachment = XCTAttachment(string: report)
        attachment.name = "report.md"
        attachment.lifetime = .keepAlways
        add(attachment)

        for step in steps { XCTAssertTrue(step.ok, "\(step.name): \(step.value)") }
    }

    private static func write(_ markdown: String) throws {
        let directory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("terminal-harness")
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try markdown.write(
            toFile: (directory as NSString).appendingPathComponent("report-refresh.md"), atomically: true,
            encoding: .utf8)
        try markdown.write(
            toFile: (directory as NSString).appendingPathComponent("report.md"), atomically: true,
            encoding: .utf8)
    }
}
