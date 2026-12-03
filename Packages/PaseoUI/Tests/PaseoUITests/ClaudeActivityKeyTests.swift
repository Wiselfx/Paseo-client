import Foundation
import PaseoKit
import PaseoProtocol
import PaseoStore
import XCTest

@testable import PaseoUI

/// The silence clock reads `Turn.claudeActivityKey`. A running command that keeps printing must
/// advance it, or the status line reports "No response yet" while the tool is plainly working
/// (and the key must stay O(1) per streamed chunk: lengths, never grapheme counts).
@MainActor
final class ClaudeActivityKeyTests: XCTestCase {
    func testRunningShellOutputAdvancesTheActivityKey() async throws {
        let quiet = try await Self.turn(output: "line 1\n")
        let chatty = try await Self.turn(output: "line 1\nline 2\nline 3\n")
        XCTAssertNotEqual(
            quiet.claudeActivityKey, chatty.claudeActivityKey,
            "a running shell's growing output must change the activity key")
    }

    private static func turn(output: String) async throws -> Turn {
        let items: [[String: Any]] = [
            ["type": "user_message", "text": "run the build"],
            [
                "type": "tool_call", "callId": "call-shell", "name": "Bash", "status": "running",
                "error": NSNull(),
                "detail": ["type": "shell", "command": "make", "cwd": "/work/repo", "output": output],
            ],
        ]
        let page = try SyntheticHistory.page(
            turnItems: [items], agent: .init(activeTurnId: "turn-0"))
        let session = HostSession(client: SyntheticDaemonClient(page: page))
        let store = session.conversation(for: SyntheticHistory.agentId)
        var waited = 0
        while store.phase != .ready && waited < 500 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        guard store.phase == .ready, let turn = store.turns.first else {
            throw NSError(
                domain: "ClaudeActivityKeyTests", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "the store did not build a turn: \(store.phase)"])
        }
        withExtendedLifetime(session) {}
        return turn
    }
}
