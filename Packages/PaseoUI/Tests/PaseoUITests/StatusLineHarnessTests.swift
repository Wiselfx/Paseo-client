import Foundation
import PaseoKit
import PaseoProtocol
import PaseoStore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// The live status line must be one line of the same height whatever the phrase is: it sits in the
/// transcript, where a height change after layout is scroll jank. This hosts the real
/// `ClaudeLiveStatusLine` (the way `ClaudeTurnView`'s header frames it) for turns whose newest step
/// would once have put a whole command line or a paragraph in it, and measures the row. A control
/// row built the old way, with no line limit, shows the harness can see the failure. It fails when the
/// phrase is not short or the height moves, and writes `report.md` to `HARNESS_OUT`.
@MainActor
final class StatusLineHarnessTests: XCTestCase {
    private struct Case {
        let name: String
        let items: [[String: Any]]
    }

    private struct Row {
        let name: String
        let phrase: String
        let heights: [Double]
    }

    private static let user: [String: Any] = ["type": "user_message", "text": "look into the status line"]

    private static func shell(_ command: String) -> [String: Any] {
        [
            "type": "tool_call", "callId": "call-1", "name": "Bash", "status": "running", "error": NSNull(),
            "detail": ["type": "shell", "command": command, "cwd": "/work/repo"],
        ]
    }

    private static func read(_ path: String) -> [String: Any] {
        [
            "type": "tool_call", "callId": "call-2", "name": "Read", "status": "running", "error": NSNull(),
            "detail": ["type": "read", "filePath": path],
        ]
    }

    private static let cases: [Case] = [
        Case(name: "thinking (no step yet)", items: [user]),
        Case(name: "read, short name", items: [user, read("Sources/App/Main.swift")]),
        Case(name: "grep, 300+ characters", items: [user, shell(SyntheticHistory.longGrepCommand)]),
        Case(
            name: "chained build, long arguments",
            items: [
                user,
                shell(
                    "cd /Users/someone/Developer/project && FOO=bar cargo test --workspace --all-features -- --nocapture "
                        + "integration::a_module::with_a_very_long_test_name_that_goes_on_and_on --test-threads=1"),
            ]),
        Case(
            name: "read, very long file name",
            items: [
                user,
                read("Sources/App/AVeryLongFileNameThatKeepsGoingAndGoing+WithSomeExtensionsAndMore+Everything.swift"),
            ]),
        Case(
            name: "reasoning clause, a whole sentence",
            items: [
                user,
                [
                    "type": "reasoning",
                    "text":
                        "I am reading through the entire repository structure and every single configuration file "
                        + "in order to understand how all of the pieces fit together before I change anything at all.",
                ],
            ]),
    ]

    private static let widths: [Double] = [393, 320]
    private static let sizes: [(String, DynamicTypeSize)] = [("large", .large), ("accessibility3", .accessibility3)]

    func testLongPhraseKeepsTheRowHeight() async throws {
        var rows: [Row] = []
        var baseline: [String: Double] = [:]
        var notes: [String] = []

        for (sizeName, size) in Self.sizes {
            for width in Self.widths {
                let key = "\(sizeName) @ \(Int(width))"
                for testCase in Self.cases {
                    let turn = try await Self.turn(items: testCase.items)
                    let phrase = ClaudeActivity.current(for: turn).text
                    XCTAssertLessThanOrEqual(
                        phrase.count, ClaudeActivityLabel.maxLength, "\(testCase.name): \(phrase.count) characters")
                    XCTAssertFalse(phrase.contains("\n"), "\(testCase.name): the phrase has a line break")

                    let hosted = Self.host(
                        HStack(spacing: 8) {
                            ClaudeLiveStatusLine(turn: turn)
                            Spacer(minLength: 0)
                        }
                        .dynamicTypeSize(size), width: width)
                    // The loader animates and the wording lock fires at one second: sample across both.
                    var heights: [Double] = []
                    for pause in [0, 400, 900] {
                        try await Task.sleep(for: .milliseconds(pause))
                        heights.append(Self.height(of: hosted, width: width))
                    }
                    hosted.window.isHidden = true

                    let first = baseline[key] ?? heights[0]
                    baseline[key] = first
                    for height in heights {
                        XCTAssertEqual(
                            height, first, accuracy: 0.5,
                            "\(testCase.name) at \(key): row is \(height) pt, the short row is \(first) pt")
                    }
                    rows.append(Row(name: "\(testCase.name), \(key)", phrase: phrase, heights: heights))
                }

                // The control: the same row with the raw command and no line limit, as it used to be.
                let raw = SyntheticHistory.longGrepCommand
                let control = Self.host(
                    HStack(spacing: 6) {
                        Color.clear.frame(width: 18, height: 14)
                        Text(raw).font(.paseo(.callout))
                        Spacer(minLength: 0)
                    }
                    .frame(minHeight: 24)
                    .dynamicTypeSize(size), width: width)
                let controlHeight = Self.height(of: control, width: width)
                control.window.isHidden = true
                notes.append("control (raw command, no line limit) at \(key): \(Int(controlHeight)) pt vs \(Int(baseline[key] ?? 0)) pt")
                XCTAssertGreaterThan(controlHeight, (baseline[key] ?? 0) + 10, "the control row did not grow: the harness cannot see the bug")
            }
        }

        // The loader's own box never changes either.
        let loader = Self.host(ButterflyLoader(), width: 100, margin: 0)
        var loaderSizes: [CGSize] = []
        for pause in [0, 250, 500, 800] {
            try await Task.sleep(for: .milliseconds(pause))
            loaderSizes.append(loader.size(CGSize(width: 100, height: 100)))
        }
        loader.window.isHidden = true
        XCTAssertTrue(
            loaderSizes.allSatisfy { $0 == CGSize(width: ButterflyLoader.side, height: ButterflyLoader.side) },
            "loader sizes \(loaderSizes)")

        try Self.write(rows: rows, notes: notes, loaderSizes: loaderSizes)
    }

    // MARK: Hosting

    private static func turn(items: [[String: Any]]) async throws -> Turn {
        let page = try SyntheticHistory.page(turnItems: [items], agent: .init(activeTurnId: "turn-0"))
        let session = HostSession(client: SyntheticDaemonClient(page: page))
        let store = session.conversation(for: SyntheticHistory.agentId)
        var waited = 0
        while store.phase != .ready && waited < 500 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        guard store.phase == .ready, let turn = store.turns.first else {
            throw HarnessFailure(description: "the store did not build a turn: \(store.phase)")
        }
        withExtendedLifetime(session) {}
        return turn
    }

    private struct Hosted {
        let window: UIWindow
        /// The size SwiftUI reports for the content in a proposal, the way a self-sizing cell asks.
        let size: (CGSize) -> CGSize
    }

    private static func host<Content: View>(_ content: Content, width: Double, margin: Double = 16) -> Hosted {
        let controller = UIHostingController(rootView: content.padding(.horizontal, margin))
        // The window's own safe area (about 62 pt at the top without a scene) is not the row's.
        controller.safeAreaRegions = []
        let frame = CGRect(x: 0, y: 0, width: width, height: 400)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = frame
        } else {
            window = UIWindow(frame: frame)
        }
        window.rootViewController = controller
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        return Hosted(window: window, size: { controller.sizeThatFits(in: $0) })
    }

    private static func height(of hosted: Hosted, width: Double) -> Double {
        Double(hosted.size(CGSize(width: width, height: 4000)).height)
    }

    private struct HarnessFailure: Error, CustomStringConvertible {
        let description: String
    }

    // MARK: Report

    private static func write(rows: [Row], notes: [String], loaderSizes: [CGSize]) throws {
        var lines = [
            "# Status line row height by phrase",
            "",
            "Real `ClaudeLiveStatusLine` in the transcript header's HStack, sampled at 0, 0.4 and 1.3 s.",
            "",
            "| case | phrase | chars | heights (pt) |",
            "|---|---|---|---|",
        ]
        for row in rows {
            let heights = row.heights.map { $0.formatted(.number.precision(.fractionLength(1))) }.joined(separator: " / ")
            lines.append("| \(row.name) | \(row.phrase) | \(row.phrase.count) | \(heights) |")
        }
        lines += ["", "## Controls", ""] + notes.map { "- \($0)" }
        lines += ["", "Loader box over time: " + loaderSizes.map { "\(Int($0.width))x\(Int($0.height))" }.joined(separator: ", ")]
        let markdown = lines.joined(separator: "\n") + "\n"
        print(markdown)
        let out =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("status-line-harness")
        try FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)
        try markdown.write(toFile: (out as NSString).appendingPathComponent("report.md"), atomically: true, encoding: .utf8)
    }
}
