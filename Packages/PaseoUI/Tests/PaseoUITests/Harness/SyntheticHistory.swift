import Foundation
import PaseoProtocol

/// A finished conversation as the daemon would send it: one tail page of timeline entries. The
/// content of turn `i` depends only on `i`, so every run (and every scenario) sees the same history.
enum SyntheticHistory {
    static let agentId = "agent-1"
    static let epoch = "synthetic-epoch"
    static let firstSeq = 100

    /// What turn `index` contains, for the report's labels.
    static func kind(_ index: Int) -> String {
        switch index % 10 {
        case 0: "prose"
        case 1: "code14"
        case 2: "code30"
        case 3: "table"
        case 4: "listTable"
        case 5: "quote"
        case 6: "list"
        case 7: "work6"
        case 8: index % 20 == 8 ? "mermaid" : "proseTable"
        default: "mixed"
        }
    }

    /// A 300-character `grep` line, the shape of command that used to come out whole in the status line.
    static let longGrepCommand =
        "grep -rnE \"(ClaudeLiveStatusLine|ClaudeActivity|ClaudeReasoningClause|ClaudeSweepLabel|ButterflyLoader)\" "
        + "--include=*.swift --include=*.md --exclude-dir=.build --exclude-dir=DerivedData "
        + "Packages/PaseoUI/Sources/PaseoUI/Conversation/Turn Packages/PaseoUI/Sources/PaseoUI/DesignSystem "
        + "Packages/PaseoUI/Tests/PaseoUITests | sort -u | head -200"

    /// The agent snapshot a scenario wants beside its timeline. `activeTurnId` makes the store
    /// report a running turn (the composer's Stop state); `fastMode` shows the Fast chip.
    struct AgentSeed {
        var activeTurnId: String? = nil
        var fastMode = false
    }

    /// `runningTail` leaves the last turn open: its answer is dropped, its newest step is a running
    /// shell call with `longGrepCommand`, and the page's agent snapshot names it the active turn, so
    /// the store builds it `.running` and the transcript shows the live status line under it.
    static func page(
        turns: Int, agent: AgentSeed? = nil, runningTail: Bool = false, fileLinkHeavy: Bool = false
    ) throws -> FetchAgentTimelineRequest.Response {
        var perTurn = (0..<turns).map { items(forTurn: $0, fileLinkHeavy: fileLinkHeavy) }
        var agent = agent
        if runningTail, !perTurn.isEmpty {
            var open = perTurn[turns - 1].filter { ($0["type"] as? String) != "assistant_message" }
            open.append([
                "type": "tool_call", "callId": "call-live", "name": "Bash", "status": "running",
                "error": NSNull(), "detail": ["type": "shell", "command": longGrepCommand, "cwd": "/work/repo"],
            ])
            perTurn[turns - 1] = open
            var seed = agent ?? AgentSeed()
            seed.activeTurnId = "turn-\(turns - 1)"
            agent = seed
        }
        return try page(turnItems: perTurn, agent: agent)
    }

    /// One page whose turn `i` holds `turnItems[i]`, with `agent`'s snapshot beside it if given.
    static func page(turnItems: [[[String: Any]]], agent: AgentSeed?) throws -> FetchAgentTimelineRequest.Response {
        var entries: [[String: Any]] = []
        var seq = firstSeq
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for (index, items) in turnItems.enumerated() {
            let turnId = "turn-\(index)"
            for item in items {
                let stamp = formatter.string(from: Date(timeIntervalSince1970: 1_790_000_000 + Double(seq) * 3))
                var entry: [String: Any] = [
                    "provider": "synthetic", "item": item, "turnId": turnId, "timestamp": stamp,
                    "seqStart": seq, "seqEnd": seq,
                ]
                // The completed-turn footer's "Turn stats" button (CH20) draws only when the
                // anchor entry carries metrics; the last message is the turn's anchor.
                if item["type"] as? String == "assistant_message", index % 3 == 0 {
                    entry["turnMetrics"] = [
                        ["label": "Input", "value": "\(420 + index * 13)"],
                        ["label": "Output", "value": "\(180 + index * 7)"],
                        ["label": "Cost", "value": "$0.0\(index % 10)", "tone": "ok"],
                    ]
                }
                entries.append(entry)
                seq += 1
            }
        }
        var payload: [String: Any] = [
            "requestId": "synthetic-tail", "agentId": agentId, "direction": "tail", "epoch": epoch,
            "reset": false, "staleCursor": false, "gap": false,
            "window": ["minSeq": firstSeq, "maxSeq": seq - 1, "nextSeq": seq],
            "startCursor": ["epoch": epoch, "seq": firstSeq],
            "endCursor": ["epoch": epoch, "seq": seq - 1],
            "hasOlder": false, "hasNewer": false, "entries": entries,
        ]
        if let agent { payload["agent"] = snapshot(agent, stamp: formatter.string(from: .now)) }
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try JSONDecoder().decode(FetchAgentTimelineRequest.Response.self, from: data)
    }

    /// A complete `AgentSnapshot` payload: the fields the decoder requires plus the two this
    /// harness drives (the active turn and the Fast toggle).
    private static func snapshot(_ seed: AgentSeed, stamp: String) -> [String: Any] {
        var payload: [String: Any] = [
            "id": agentId, "provider": "claude", "cwd": "/work/repo",
            "model": "claude-sonnet-4-5", "title": "Synthetic agent",
            "status": seed.activeTurnId == nil ? "idle" : "running",
            "createdAt": stamp, "updatedAt": stamp,
            "currentModeId": "build", "availableModes": [Any](), "pendingPermissions": [Any](),
            "features": [
                ["type": "toggle", "id": "fast_mode", "label": "Fast", "value": seed.fastMode]
            ],
        ]
        if let turnId = seed.activeTurnId {
            payload["activeTurn"] = ["turnId": turnId, "startedAt": stamp]
        }
        return payload
    }

    // MARK: Turns

    static func items(forTurn index: Int, fileLinkHeavy: Bool = false) -> [[String: Any]] {
        var rng = SplitMix64(seed: 0xC0FF_EE00 &+ UInt64(index) &* 7919)
        var out: [[String: Any]] = []
        out.append(["type": "user_message", "text": userText(index, &rng)])

        let kind = kind(index)
        if kind == "mixed" {
            out.append(["type": "assistant_message", "text": SyntheticText.paragraph(&rng, sentences: 2)])
        }
        let toolCount = kind == "work6" ? 6 : (index % 4 == 0 ? 0 : 1 + index % 3)
        if toolCount > 0 || index % 6 == 0 {
            out.append(["type": "reasoning", "text": SyntheticText.paragraph(&rng, sentences: 2)])
        }
        for k in 0..<toolCount { out.append(toolCall(turn: index, k: k, &rng)) }
        out.append([
            "type": "assistant_message",
            "text": answer(index, kind: kind, fileLinkHeavy: fileLinkHeavy, &rng),
        ])
        // A spoken reply after the turn's answer: a `speak` tool call in the daemon's
        // unnormalized detail draws as `SpeakMessageRow`, not as work (CH48), and stays on the
        // page when the turn folds.
        if index % 10 == 6 {
            out.append([
                "type": "tool_call", "callId": "speak-\(index)", "name": "speak", "status": "completed",
                "error": NSNull(),
                "detail": [
                    "type": "unknown",
                    "input": "Here is the spoken reply for turn \(index): "
                        + SyntheticText.sentence(&rng, words: 9),
                ],
            ])
        }
        return out
    }

    private static func userText(_ index: Int, _ rng: inout SplitMix64) -> String {
        if index % 5 == 0 {
            // A long, multi-line request.
            var lines = ["Please look into the following and tell me what you find:"]
            for _ in 0..<(3 + rng.int(3)) { lines.append("- " + SyntheticText.sentence(&rng, words: 7 + rng.int(9))) }
            lines.append("")
            lines.append(SyntheticText.paragraph(&rng, sentences: 2))
            lines.append("Thanks.")
            return lines.joined(separator: "\n")
        }
        if index % 7 == 0 { return SyntheticText.paragraph(&rng, sentences: 2) }
        return SyntheticText.sentence(&rng, words: 4 + rng.int(8))
    }

    private static func answer(
        _ index: Int, kind: String, fileLinkHeavy: Bool, _ rng: inout SplitMix64
    ) -> String {
        func p(_ n: Int = 2) -> String { SyntheticText.paragraph(&rng, sentences: n) }
        let text: String
        switch kind {
        case "prose":
            text = SyntheticText.paragraphs(&rng, count: 3 + rng.int(2), sentences: 2...5)
        case "code14":
            text = [p(), SyntheticText.codeBlock(&rng, lines: 14), p(1)].joined(separator: "\n\n")
        case "code30":
            text = [p(), SyntheticText.codeBlock(&rng, lines: 30), p(2)].joined(separator: "\n\n")
        case "table":
            text = [p(1), SyntheticText.tableRows(&rng, rows: 3 + index % 4), p(2)]
                .joined(separator: "\n\n")
        case "listTable":
            let list =
                "- " + SyntheticText.sentence(&rng, words: 8) + "\n- " + SyntheticText.sentence(&rng, words: 10)
                + " Details:\n\n" + SyntheticText.tableRows(&rng, rows: 3, indent: "  ") + "\n\n- "
                + SyntheticText.sentence(&rng, words: 7)
            text = [p(1), list, p(1)].joined(separator: "\n\n")
        case "quote":
            // A callout and a quote in the same answer, plus the paragraph around them.
            text = [SyntheticText.admonition(&rng), SyntheticText.quote(&rng, lines: 3), p(3)]
                .joined(separator: "\n\n")
        case "list":
            text = [p(1), SyntheticText.bullets(&rng, count: 6), p(1)].joined(separator: "\n\n")
        case "work6":
            text = SyntheticText.paragraphs(&rng, count: 2, sentences: 2...4)
        case "mermaid":
            text = [p(1), SyntheticText.mermaid, p(2)].joined(separator: "\n\n")
        case "proseTable":
            text = [p(2), SyntheticText.tableRows(&rng, rows: 4)].joined(separator: "\n\n")
        default:
            // mixed: everything once.
            text = [
                p(2), SyntheticText.quote(&rng, lines: 2), SyntheticText.bullets(&rng, count: 4),
                SyntheticText.codeBlock(&rng, lines: 26), SyntheticText.tableRows(&rng, rows: 3), p(2),
            ].joined(separator: "\n\n")
        }
        guard fileLinkHeavy else { return text }
        return text + "\n\n" + fileLinkParagraphs(index)
    }

    /// Bare workspace paths, so the prose pre-pass turns each into a `paseo-file:` link among
    /// other text. That is the shape the file-link long-press menu serves (cb5bcb5a60): every
    /// answer then holds at least two paragraphs the old renderer draws with `Text` and the new
    /// one with `MarkdownLinkedText`.
    private static func fileLinkParagraphs(_ index: Int) -> String {
        let swift = "Sources/App/File\(index).swift"
        let notes = "notes/turn-\(index).md"
        return [
            "Updated \(swift) and wrote \(notes) beside it.",
            "The change is in \(swift):12; the notes are in \(notes).",
        ].joined(separator: "\n\n")
    }

    private static func toolCall(turn: Int, k: Int, _ rng: inout SplitMix64) -> [String: Any] {
        let callId = "call-\(turn)-\(k)"
        let file = "Sources/App/File\(turn)x\(k).swift"
        let detail: [String: Any]
        let name: String
        switch (turn + k) % 5 {
        case 0:
            name = "Bash"
            var out: [String] = []
            for line in 0..<(4 + rng.int(8)) { out.append("line \(line): " + SyntheticText.sentence(&rng, words: 5)) }
            detail = [
                "type": "shell", "command": "swift test --filter Suite\(k)", "cwd": "/work/repo",
                "output": out.joined(separator: "\n"), "exitCode": 0,
            ]
        case 1:
            name = "Read"
            detail = ["type": "read", "filePath": file, "content": "let value\(k) = \(rng.int(100))\nprint(value\(k))"]
        case 2:
            name = "Edit"
            detail = [
                "type": "edit", "filePath": file, "oldString": "let a = 1", "newString": "let a = 2",
                "unifiedDiff": "@@ -1,2 +1,2 @@\n-let a = 1\n+let a = 2\n print(a)",
            ]
        case 3:
            name = "Grep"
            detail = [
                "type": "search", "query": "needle\(k)", "toolName": "grep",
                "content": "\(file):3: needle\(k)\n\(file):9: needle\(k)", "filePaths": [file],
                "numFiles": 1, "numMatches": 2,
            ]
        default:
            name = "Write"
            detail = ["type": "write", "filePath": file, "content": "struct Made\(k) {}\n"]
        }
        return [
            "type": "tool_call", "callId": callId, "name": name, "status": "completed",
            "error": NSNull(), "detail": detail,
        ]
    }
}
