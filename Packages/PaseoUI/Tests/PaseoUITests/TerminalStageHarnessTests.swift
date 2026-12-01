import Foundation
import PaseoKit
import PaseoProtocol
import QuartzCore
import SwiftTerm
import SwiftUI
import UIKit
import XCTest

@testable import PaseoStore
@testable import PaseoUI

/// Drives the real `PaseoTerminalView` (the stage's building block) against a real
/// `TerminalsStore`, in a window, with a scripted daemon. It pins what the bare-surface harnesses
/// cannot see: that the representable attaches with a measured grid, that selecting a tab reaches
/// the emulator (a covered tab stops drawing, showing it repaints), and that the replay guards
/// hold: generated replies never reach the PTY while a snapshot streams in, however slowly, and a
/// replay whose end marker never arrives releases input.
@MainActor
final class TerminalStageHarnessTests: XCTestCase {
    private struct Step {
        let name: String
        let value: String
        let ok: Bool
    }

    private func wait(_ milliseconds: Int) async throws {
        try await Task.sleep(for: .milliseconds(milliseconds))
    }

    /// Polls until `condition` holds or `seconds` pass.
    private func until(_ seconds: Double = 5, _ condition: () -> Bool) async throws -> Bool {
        let deadline = CACurrentMediaTime() + seconds
        while CACurrentMediaTime() < deadline {
            if condition() { return true }
            try await wait(25)
        }
        return condition()
    }

    private func surfaces(in view: UIView) -> [PaseoTerminalSurface] {
        var found: [PaseoTerminalSurface] = []
        if let surface = view as? PaseoTerminalSurface { found.append(surface) }
        for child in view.subviews { found += surfaces(in: child) }
        return found
    }

    private func frame(_ slot: UInt8, _ opcode: TerminalStreamOpcode, _ text: String = "") -> Data {
        TerminalStreamFrame(opcode: opcode, slot: slot, payload: Data(text.utf8)).encoded
    }

    func testStageLifecycleAndReplayGuards() async throws {
        let counter = HarnessFrameCounter()
        TerminalView.onFramePresented = { counter.record() }
        defer { TerminalView.onFramePresented = nil }

        let client = HarnessTerminalDaemonClient()
        let store = TerminalsStore(client: client)
        let info = try JSONDecoder().decode(
            ServerInfo.self,
            from: Data(
                #"{"serverId":"harness","features":{"terminal-restore-modes":true,"terminal-size-ownership":true}}"#
                    .utf8))
        await store.handle(connection: .connected(info))

        let selection = HarnessStageSelection(selected: "a")
        let controller = UIHostingController(
            rootView: HarnessTerminalStageScreen(
                store: store, selection: selection, terminalIds: ["a", "b"]))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        var steps: [Step] = []

        // 1. Both terminals attach, with a grid measured from layout (never 0x0).
        let attached = try await until { client.slot(for: "a") != nil && client.slot(for: "b") != nil }
        let restore = client.subscribes.first?.restore?.size
        steps.append(Step(
            name: "every mounted terminal attaches with its measured grid",
            value: "attached \(attached), grid \(restore?.cols ?? 0)x\(restore?.rows ?? 0)",
            ok: attached && (restore?.cols ?? 0) > 0 && (restore?.rows ?? 0) > 0))
        guard attached, let slotA = client.slot(for: "a"), let slotB = client.slot(for: "b") else {
            try finish(steps, window: window)
            return
        }
        try await wait(300)

        let all = surfaces(in: controller.view)
        steps.append(Step(name: "the stage hosts one emulator per terminal", value: "\(all.count)", ok: all.count == 2))

        // 2. A live query is answered (the control for the replay checks below).
        store.handle(binaryFrame: frame(slotA, .output, "\u{1b}[6n"))
        let answered = try await until(2) { client.typed(for: "a").contains { $0.hasPrefix("\u{1b}[") } }
        steps.append(Step(name: "a live cursor-position query is answered to the PTY", value: answered ? "yes" : "no", ok: answered))

        // 3. A hidden tab keeps parsing but stops drawing; the visible one is the control.
        try await wait(300)
        counter.reset()
        for index in 0..<20 {
            store.handle(binaryFrame: frame(slotA, .output, "shown \(index)\r\n"))
            try await wait(15)
        }
        try await wait(250)
        let shownFrames = counter.count
        try await wait(300)
        counter.reset()
        for index in 0..<20 {
            store.handle(binaryFrame: frame(slotB, .output, "hidden \(index)\r\n"))
            try await wait(15)
        }
        try await wait(250)
        let hiddenFrames = counter.count
        steps.append(Step(
            name: "a hidden tab presents (almost) no frames while its output arrives",
            value: "\(hiddenFrames) frames hidden vs \(shownFrames) shown",
            ok: hiddenFrames <= 2 && hiddenFrames < shownFrames))
        let hiddenSurface = surfaces(in: controller.view).first {
            $0.visibleRowsText(0..<200).joined(separator: "\n").contains("hidden 19")
        }
        steps.append(Step(name: "a hidden tab keeps parsing", value: hiddenSurface == nil ? "no" : "yes", ok: hiddenSurface != nil))

        // 4. Selecting the hidden tab repaints it with no new output.
        counter.reset()
        selection.selected = "b"
        try await wait(400)
        steps.append(Step(name: "selecting a tab repaints it without new output", value: "\(counter.count) frames", ok: counter.count >= 1))

        // 5. A snapshot that streams in slowly (longer than the stall timeout) while it keeps
        // asking for the cursor position: none of the answers reaches the PTY, and the user's
        // keystrokes during it are dropped.
        let before = client.typed(for: "b").count
        store.handle(binaryFrame: frame(slotB, .replayBegin))
        var keystrokeDuringReplay = false
        for index in 0..<5 {
            store.handle(binaryFrame: frame(slotB, .replayData, "snapshot \(index)\r\n\u{1b}[6n"))
            try await wait(900)
            if index == 2, let surface = hiddenSurface {
                surface.insertText("x")
                keystrokeDuringReplay = true
            }
        }
        let leaked = Array(client.typed(for: "b").dropFirst(before))
        steps.append(Step(
            name: "a 4.5 s replay leaks no generated reply and no keystroke to the PTY",
            value: leaked.isEmpty ? "nothing sent" : "sent \(leaked)",
            ok: keystrokeDuringReplay && leaked.isEmpty))

        // 6. Its end marker never arrives: after the stall timeout input flows again.
        try await wait(3500)
        hiddenSurface?.insertText("y")
        let released = try await until(2) { client.typed(for: "b").dropFirst(before).contains("y") }
        steps.append(Step(name: "a replay with no end marker releases input after the stall timeout", value: released ? "yes" : "no", ok: released))

        try finish(steps, window: window)
    }

    private func finish(_ steps: [Step], window: UIWindow) throws {
        window.isHidden = true
        var report = "# Terminal stage harness\n\n"
        report += "The real PaseoTerminalView in a window, against a real TerminalsStore and a scripted daemon.\n\n"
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
            toFile: (directory as NSString).appendingPathComponent("report-stage.md"), atomically: true,
            encoding: .utf8)
    }
}
