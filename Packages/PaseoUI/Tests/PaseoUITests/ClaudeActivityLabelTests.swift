import XCTest

@testable import PaseoUI

final class ClaudeActivityLabelTests: XCTestCase {
    func testShellCommandsBecomeAVerbAndAShortTarget() {
        let cases: [(String, String?)] = [
            ("grep -rn \"foo bar\" Sources/App", "Searching App"),
            ("rg -n needle", "Searching"),
            ("cat Sources/App/Main.swift", "Reading Main.swift"),
            ("ls -la", "Listing"),
            ("ls Sources", "Listing Sources"),
            ("cd /x && git status --short", "Running git status"),
            ("FOO=1 npm run build --silent", "Running npm run build"),
            ("sudo swift test --filter Suite", "Running swift test"),
            ("python3 script.py --flag", "Running python3"),
            ("/usr/bin/env bash -lc 'echo hi'", "Running bash"),
            ("find . -name '*.swift' | wc -l", "Searching"),
            ("   \n", nil),
            ("", nil),
        ]
        for (command, expected) in cases {
            XCTAssertEqual(ClaudeActivityLabel.shell(command), expected, command)
        }
    }

    func testAPipeInsideQuotesDoesNotSplitTheCommand() {
        let command = "grep -rnE \"(One|Two|Three)\" Packages/PaseoUI/Sources | sort -u | head -200"
        XCTAssertEqual(ClaudeActivityLabel.shell(command), "Searching Sources")
    }

    func testALongCommandNeverComesOutWhole() {
        let command = String(repeating: "grep -rn something --include=*.swift Sources/Very/Long/Path ", count: 20)
        let label = ClaudeActivityLabel.shell(command)
        XCTAssertNotNil(label)
        XCTAssertLessThanOrEqual(label?.count ?? 0, ClaudeActivityLabel.maxLength)
        XCTAssertFalse(label?.contains("--include") ?? true)
    }

    func testClampKeepsShortTextAndCutsLongTextAtAWord() {
        XCTAssertEqual(ClaudeActivityLabel.clamp("Thinking…"), "Thinking…")
        XCTAssertEqual(ClaudeActivityLabel.clamp("Reading\n  a   file"), "Reading a file")
        let long = String(repeating: "Looking at every single file in the repository. ", count: 40)
        let clamped = ClaudeActivityLabel.clamp(long)
        XCTAssertLessThanOrEqual(clamped.count, ClaudeActivityLabel.maxLength)
        XCTAssertTrue(clamped.hasSuffix("…"))
        XCTAssertFalse(clamped.contains("\n"))
        let unbroken = ClaudeActivityLabel.clamp(String(repeating: "x", count: 5_000))
        XCTAssertEqual(unbroken.count, ClaudeActivityLabel.maxLength)
    }

    func testShortNameKeepsTheStartAndTheExtension() {
        XCTAssertEqual(ClaudeActivityLabel.shortName("Main.swift"), "Main.swift")
        let name = ClaudeActivityLabel.shortName("AVeryLongFileNameThatKeepsGoingAndGoing+Extensions.swift")
        XCTAssertLessThanOrEqual(name.count, ClaudeActivityLabel.maxNameLength)
        XCTAssertTrue(name.hasPrefix("AVeryLong"))
        XCTAssertTrue(name.hasSuffix(".swift"))
    }

    func testEveryActivityTextFitsOnOneShortLine() {
        let long = String(repeating: "word ", count: 200)
        let activities: [ClaudeActivity] = [
            .thinking, .writing, .preparingToolCall, .runningTools, .reading(long), .editing(long),
            .writingFile(long), .model(long), .model("two\nlines"),
        ]
        for activity in activities {
            XCTAssertLessThanOrEqual(activity.text.count, ClaudeActivityLabel.maxLength, "\(activity)")
            XCTAssertFalse(activity.text.contains("\n"), "\(activity)")
        }
    }
}
