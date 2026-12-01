import Foundation
import SwiftTerm
import UIKit
import XCTest

@testable import PaseoUI

/// Pins the bytes the terminal sends for the keyboard call sequences that glide typing,
/// corrections, composition and holding delete produce. The sequences are what UIKit's text
/// input system sends to a `UITextInput` (`insertText`, `setMarkedText`, `unmarkText`,
/// `replace`, `deleteBackward`), replayed against the real `PaseoTerminalSurface`.
///
/// What it cannot do: a real swipe (velocity, the keyboard's own language model) is only on
/// device; this checks the half of the pipe that is ours.
@MainActor
final class TerminalInputHarnessTests: XCTestCase {
    private struct Result {
        let name: String
        let expected: String
        let actual: String
        var passed: Bool { expected == actual }
    }

    private struct Rig {
        let surface: PaseoTerminalSurface
        let delegate: HarnessTerminalDelegate
        let window: UIWindow

        func range(_ start: Int, _ end: Int) -> UITextRange {
            let from = surface.position(from: surface.beginningOfDocument, offset: start)!
            let to = surface.position(from: surface.beginningOfDocument, offset: end)!
            return surface.textRange(from: from, to: to)!
        }
    }

    private static let bs = "\u{7f}"

    private func makeRig() -> Rig {
        let surface = PaseoTerminalSurface(frame: CGRect(x: 0, y: 0, width: 393, height: 600), font: PaseoTerminalFont.current())
        let delegate = HarnessTerminalDelegate()
        surface.terminalDelegate = delegate
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 393, height: 852))
        let controller = UIViewController()
        controller.view.addSubview(surface)
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return Rig(surface: surface, delegate: delegate, window: window)
    }

    /// Runs `body` on a fresh rig and records what the PTY would have received.
    private func run(_ name: String, expect expected: String, _ body: (Rig) -> Void) -> Result {
        let rig = makeRig()
        body(rig)
        let result = Result(name: name, expected: expected, actual: rig.delegate.text)
        rig.window.isHidden = true
        return result
    }

    func testKeyboardSequencesProduceExactBytes() throws {
        var results: [Result] = []
        let bs = Self.bs

        results.append(run("a swiped word, then a space", expect: "hello ") { rig in
            rig.surface.insertText("hello")
            rig.surface.insertText(" ")
        })
        results.append(run("two swiped words", expect: "hello world") { rig in
            rig.surface.insertText("hello")
            rig.surface.insertText(" ")
            rig.surface.insertText("world")
        })
        results.append(run("a composition commits once", expect: "helo") { rig in
            rig.surface.setMarkedText("helo", selectedRange: NSRange(location: 4, length: 0))
            rig.surface.unmarkText()
        })
        results.append(run("a composition growing letter by letter commits once", expect: "ni") { rig in
            rig.surface.setMarkedText("n", selectedRange: NSRange(location: 1, length: 0))
            rig.surface.setMarkedText("ni", selectedRange: NSRange(location: 2, length: 0))
            rig.surface.unmarkText()
        })
        results.append(run("a correction over marked text is applied, not dropped", expect: "the ") { rig in
            rig.surface.setMarkedText("teh", selectedRange: NSRange(location: 3, length: 0))
            rig.surface.replace(rig.surface.markedTextRange!, withText: "the ")
            // The system closes the composition afterwards; that must add nothing.
            rig.surface.unmarkText()
        })
        results.append(run("a correction of committed text deletes then retypes", expect: "teh " + bs + bs + bs + bs + "the ") { rig in
            rig.surface.insertText("teh ")
            rig.surface.replace(rig.range(0, 4), withText: "the ")
        })
        results.append(run(
            "a replacement reaching out of the composition commits it first",
            expect: "hi teh" + bs + bs + bs + bs + bs + "ey the"
        ) { rig in
            rig.surface.insertText("hi ")
            rig.surface.setMarkedText("teh", selectedRange: NSRange(location: 3, length: 0))
            rig.surface.replace(rig.range(1, 6), withText: "ey the")
        })
        results.append(run("deleting a swiped word with one range replace", expect: "hello world" + String(repeating: bs, count: 5)) { rig in
            rig.surface.insertText("hello world")
            rig.surface.replace(rig.range(6, 11), withText: "")
        })
        results.append(run("delete sends one backspace per press", expect: "ab" + bs + bs) { rig in
            rig.surface.insertText("ab")
            rig.surface.deleteBackward()
            rig.surface.deleteBackward()
        })
        results.append(run("delete over a wide character and an emoji is one backspace each", expect: "日本語🙂" + bs + bs) { rig in
            rig.surface.insertText("日本語🙂")
            rig.surface.deleteBackward()
            rig.surface.deleteBackward()
        })
        results.append(run("replacing an emoji deletes one character", expect: "a🙂" + bs + "b") { rig in
            rig.surface.insertText("a🙂")
            rig.surface.replace(rig.range(1, 3), withText: "b")
        })
        // The program deletes before its cursor, so a range that ends elsewhere needs the cursor
        // moved there first (left and right arrows, as the space-bar trackpad sends).
        let left = "\u{1b}[D"
        let right = "\u{1b}[C"
        results.append(run(
            "a correction ending before the caret moves the cursor to it first",
            expect: "echo hello" + String(repeating: left, count: 8) + bs + bs + "l"
        ) { rig in
            rig.surface.insertText("echo hello")
            rig.surface.replace(rig.range(0, 2), withText: "l")
        })
        results.append(run(
            "a correction reaching past the caret moves the cursor right first",
            expect: "hello world" + String(repeating: right, count: 3) + String(repeating: bs, count: 8) + "x"
        ) { rig in
            rig.surface.insertText("hello world")
            // The trackpad has put the caret after "hello" (it sends its own arrows).
            rig.surface.selectedTextRange = rig.range(5, 5)
            rig.surface.replace(rig.range(0, 8), withText: "x")
        })
        results.append(run(
            "typing after a mid-line correction continues at the corrected spot",
            expect: "echo hello" + String(repeating: left, count: 8) + bs + bs + "l" + "!"
        ) { rig in
            rig.surface.insertText("echo hello")
            rig.surface.replace(rig.range(0, 2), withText: "l")
            rig.surface.insertText("!")
        })
        results.append(run("a held delete over text the program wrote keeps sending", expect: String(repeating: bs, count: 6)) { rig in
            rig.surface.feed(text: "$ echo hi")
            for _ in 0..<6 { rig.surface.deleteBackward() }
        })
        results.append(run("return after typing sends the carriage return", expect: "ls\r") { rig in
            rig.surface.insertText("ls")
            rig.surface.insertText("\n")
        })

        // The traits that keep the keyboard's own text features out of the terminal.
        let rig = makeRig()
        let traits: [(String, Bool)] = [
            ("autocorrection off", rig.surface.autocorrectionType == .no),
            ("spell checking off", rig.surface.spellCheckingType == .no),
            ("smart quotes off", rig.surface.smartQuotesType == .no),
            ("smart dashes off", rig.surface.smartDashesType == .no),
            ("inline predictions off", rig.surface.inlinePredictionType == .no),
            ("math completion off", rig.surface.mathExpressionCompletionType == .no),
            ("writing tools off", rig.surface.writingToolsBehavior == .none),
        ]
        rig.window.isHidden = true

        var report = "# Terminal input harness\n\n"
        report += "Replays the UITextInput call sequences of glide typing, corrections, composition and holding delete against the real PaseoTerminalSurface and records the bytes sent to the PTY.\n\n"
        report += "| Sequence | Expected | Actual | |\n|---|---|---|---|\n"
        for result in results {
            report += "| \(result.name) | `\(Self.visible(result.expected))` | `\(Self.visible(result.actual))` | \(result.passed ? "ok" : "MISMATCH") |\n"
        }
        report += "\n## Traits\n\n"
        for (name, ok) in traits { report += "- \(name): \(ok ? "ok" : "FAILED")\n" }
        print(report)
        try Self.write(report, name: "input")
        let attachment = XCTAttachment(string: report)
        attachment.name = "report.md"
        attachment.lifetime = .keepAlways
        add(attachment)

        for result in results {
            XCTAssertEqual(result.actual, result.expected, result.name)
        }
        for (name, ok) in traits { XCTAssertTrue(ok, name) }
    }

    /// Control bytes made readable in the report.
    private static func visible(_ text: String) -> String {
        text.unicodeScalars.map { scalar -> String in
            switch scalar.value {
            case 0x7f: "⌫"
            case 0x0d: "⏎"
            case 0x1b: "⎋"
            case 0x09: "⇥"
            default: String(scalar)
            }
        }.joined()
    }

    private static func write(_ markdown: String, name: String) throws {
        let directory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("terminal-harness")
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        try markdown.write(
            toFile: (directory as NSString).appendingPathComponent("report-\(name).md"), atomically: true,
            encoding: .utf8)
        // The workflow prints report.md; keep the newest harness's report there too.
        try markdown.write(
            toFile: (directory as NSString).appendingPathComponent("report.md"), atomically: true,
            encoding: .utf8)
    }
}
