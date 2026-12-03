import Foundation
import PaseoProtocol

/// Deterministic daemon payloads for the performance baseline. Everything is built as the daemon
/// would send it and decoded by the production response types, so the stores and the transcript
/// engine build the model through their own code.
enum PerfFixtures {
    static let epoch = "synthetic-epoch"
    static let firstSeq = 100
    static let baseTimestamp: TimeInterval = 1_795_000_000

    private static func iso(_ time: TimeInterval) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date(timeIntervalSince1970: time))
    }

    private static func decode<T: Decodable>(_ object: [String: Any], as type: T.Type) throws -> T {
        let data = try JSONSerialization.data(withJSONObject: object)
        return try JSONDecoder().decode(type, from: data)
    }

    // MARK: Timeline

    /// A completed conversation: `turns` turns, each with a user prompt, reasoning, two tool calls
    /// and a Markdown answer (code, tables, lists, quotes and local-image syntax on a rotation).
    /// Five entries per turn means 400 turns is 2,000 timeline entries.
    static func timelinePage(
        agentId: String, turns: Int, entriesPerTurn: Int = 5, hasOlder: Bool = true,
        runningTail: Bool = false
    ) throws -> FetchAgentTimelineRequest.Response {
        try decode(
            timelinePayload(
                agentId: agentId, turns: turns, entriesPerTurn: entriesPerTurn,
                hasOlder: hasOlder, runningTail: runningTail),
            as: FetchAgentTimelineRequest.Response.self)
    }

    /// The same page as JSON, so a journey can include the wire decode in the time it measures.
    static func timelinePageData(
        agentId: String, turns: Int, entriesPerTurn: Int = 5, hasOlder: Bool = true,
        runningTail: Bool = false
    ) throws -> Data {
        try JSONSerialization.data(
            withJSONObject: timelinePayload(
                agentId: agentId, turns: turns, entriesPerTurn: entriesPerTurn,
                hasOlder: hasOlder, runningTail: runningTail))
    }

    private static func timelinePayload(
        agentId: String, turns: Int, entriesPerTurn: Int, hasOlder: Bool, runningTail: Bool
    ) -> [String: Any] {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var entries: [[String: Any]] = []
        var seq = firstSeq
        let seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        for turn in 0..<turns {
            let turnId = "turn-\(turn)"
            var items: [[String: Any]] = []
            var rng = SplitMix64(seed: seed &+ UInt64(turn) &* 7919)
            items.append(["type": "user_message", "text": userText(turn, &rng)])
            items.append(["type": "reasoning", "text": SyntheticText.paragraph(&rng, sentences: 2)])
            items.append(toolCall(turn: turn, index: 0, &rng))
            if turn == turns - 1 && runningTail {
                items.append([
                    "type": "tool_call", "callId": "call-live", "name": "Bash", "status": "running",
                    "error": NSNull(),
                    "detail": [
                        "type": "shell",
                        "command": SyntheticHistory.longGrepCommand,
                        "cwd": "/work/repo",
                    ],
                ])
            } else {
                items.append(["type": "assistant_message", "text": answerMarkdown(turn, &rng)])
                items.append(toolCall(turn: turn, index: 1, &rng))
            }
            if items.count > entriesPerTurn {
                items = Array(items.prefix(entriesPerTurn))
            }
            for item in items {
                let stamp = formatter.string(
                    from: Date(timeIntervalSince1970: baseTimestamp + Double(seq) * 3))
                var entry: [String: Any] = [
                    "provider": "synthetic", "item": item, "turnId": turnId, "timestamp": stamp,
                    "seqStart": seq, "seqEnd": seq,
                ]
                if item["type"] as? String == "assistant_message", turn % 3 == 0 {
                    entry["turnMetrics"] = [
                        ["label": "Input", "value": "\(420 + turn * 13)"],
                        ["label": "Output", "value": "\(180 + turn * 7)"],
                        ["label": "Cost", "value": "$0.0\(turn % 10)", "tone": "ok"],
                    ]
                }
                entries.append(entry)
                seq += 1
            }
        }
        var payload: [String: Any] = [
            "requestId": "perf-tail", "agentId": agentId, "direction": "tail", "epoch": epoch,
            "reset": false, "staleCursor": false, "gap": false,
            "window": ["minSeq": firstSeq, "maxSeq": seq - 1, "nextSeq": seq],
            "startCursor": ["epoch": epoch, "seq": firstSeq],
            "endCursor": ["epoch": epoch, "seq": seq - 1],
            "hasOlder": hasOlder, "hasNewer": false, "entries": entries,
        ]
        if runningTail {
            payload["agent"] = agentObject(
                id: agentId, workspaceId: "ws-0", title: "Streaming agent", running: true,
                updatedAt: formatter.string(from: .now))
        }
        return payload
    }

    static func emptyTimeline(
        agentId: String, direction: FetchAgentTimelineRequest.Direction
    ) throws -> FetchAgentTimelineRequest.Response {
        let payload: [String: Any] = [
            "requestId": "perf-empty", "agentId": agentId, "direction": direction.rawValue,
            "epoch": epoch, "reset": false, "staleCursor": false, "gap": false,
            "window": ["minSeq": 0, "maxSeq": 0, "nextSeq": 1],
            "hasOlder": false, "hasNewer": false, "entries": [Any](),
        ]
        return try decode(payload, as: FetchAgentTimelineRequest.Response.self)
    }

    /// One streamed Markdown delta: the production `TimelineState` appends the text to the last
    /// assistant row in this turn, exactly as it does for live tokens.
    static func streamDelta(
        agentId: String, turnId: String, seq: Int, text: String
    ) throws -> AgentStreamPayload {
        let payload: [String: Any] = [
            "agentId": agentId,
            "event": [
                "type": "timeline",
                "item": ["type": "assistant_message", "text": text],
                "turnId": turnId,
            ],
            "timestamp": iso(baseTimestamp + Double(seq) * 0.2),
            "seq": seq,
            "epoch": epoch,
        ]
        return try decode(payload, as: AgentStreamPayload.self)
    }

    // MARK: Agents

    /// An agent directory. `workspaces` spreads the agents across that many workspace ids (the
    /// sidebar's status aggregation groups by workspace).
    static func agentsResponse(
        host: String, count: Int, workspaces: Int, base: Date = Date(timeIntervalSince1970: 1_790_000_000)
    ) throws -> FetchAgentsRequest.Response {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var entries: [[String: Any]] = []
        for index in 0..<count {
            let updated = formatter.string(
                from: base.addingTimeInterval(Double(count - index) * 30))
            let agent = agentObject(
                id: "\(host)-\(index)", workspaceId: "ws-\(index % max(workspaces, 1))",
                title: "\(host) agent \(index)", running: index % 5 == 0, updatedAt: updated,
                cwd: "/repo/\(host)")
            entries.append(["agent": agent])
        }
        let payload: [String: Any] = [
            "requestId": "perf-agents", "subscriptionId": "agents-sub", "entries": entries,
            "pageInfo": ["hasMore": false],
        ]
        return try decode(payload, as: FetchAgentsRequest.Response.self)
    }

    static func agentUpdate(
        agentId: String, workspaceId: String, running: Bool, index: Int
    ) throws -> AgentUpdate {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let agent = agentObject(
            id: agentId, workspaceId: workspaceId, title: "Agent \(index)", running: running,
            updatedAt: formatter.string(from: Date(timeIntervalSince1970: 1_795_100_000 + Double(index))))
        return try decode(["kind": "upsert", "agent": agent], as: AgentUpdate.self)
    }

    private static func agentObject(
        id: String, workspaceId: String, title: String, running: Bool, updatedAt: String,
        cwd: String = "/work/repo"
    ) -> [String: Any] {
        [
            "id": id, "provider": "claude", "cwd": cwd, "workspaceId": workspaceId,
            "model": "claude-sonnet-4-5", "title": title,
            "status": running ? "running" : "idle",
            "createdAt": updatedAt, "updatedAt": updatedAt,
            "lastActivityAt": updatedAt, "lastUserMessageAt": updatedAt,
            "currentModeId": "build", "availableModes": [Any](), "pendingPermissions": [Any](),
        ]
    }

    // MARK: Workspaces

    static func projectsResponse(count: Int) throws -> ProjectListRequest.Response {
        var projects: [[String: Any]] = []
        for index in 0..<count {
            projects.append([
                "projectId": "project-\(index)", "projectKey": "perf-\(index)",
                "projectDisplayName": "Project \(index)",
                "projectRootPath": "/repo/project-\(index)", "projectKind": "git",
            ])
        }
        return try decode(
            ["requestId": "perf-projects", "projects": projects],
            as: ProjectListRequest.Response.self)
    }

    static func workspacesResponse(
        count: Int, agentsPerWorkspace: Int
    ) throws -> FetchWorkspacesRequest.Response {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var entries: [[String: Any]] = []
        for index in 0..<count {
            let project = "project-\(index % max(count, 1))"
            let updated = formatter.string(
                from: Date(timeIntervalSince1970: 1_795_000_000 + Double(index) * 60))
            entries.append([
                "id": "ws-\(index)", "projectId": project, "projectDisplayName": "Project \(index)",
                "projectRootPath": "/repo/project-\(index)",
                "workspaceDirectory": "/repo/project-\(index)/worktree-\(index)",
                "projectKind": "git", "workspaceKind": "worktree",
                "name": "Workspace \(index)", "title": "Workspace \(index)",
                "status": "done", "statusEnteredAt": updated, "activityAt": updated,
                "createdAt": updated, "lastUserMessageAt": updated,
                "diffStat": ["additions": index % 40, "deletions": index % 11],
                "gitRuntime": [
                    "currentBranch": "perf/workspace-\(index)", "isDirty": index % 2 == 0,
                ],
                "scripts": [Any](),
                "labels": index % 4 == 0 ? (["baseline"] as [Any]) : [Any](),
            ])
        }
        let payload: [String: Any] = [
            "requestId": "perf-workspaces", "subscriptionId": "workspaces-sub",
            "entries": entries, "emptyProjects": [Any](), "pageInfo": ["hasMore": false],
        ]
        return try decode(payload, as: FetchWorkspacesRequest.Response.self)
    }

    static func subscriptionResponse(
        agentIds: [String]
    ) throws -> SetAgentTimelineSubscriptionRequest.Response {
        try decode(
            ["requestId": "perf-subscription", "agentIds": agentIds, "subscriptionId": "timeline-sub"],
            as: SetAgentTimelineSubscriptionRequest.Response.self)
    }

    static func serverInfo(serverId: String) throws -> ServerInfo {
        let payload: [String: Any] = [
            "serverId": serverId, "version": "0.17.4", "protocolVersion": 1,
            "features": ["projectList": true, "workspacePinning": true],
        ]
        return try decode(payload, as: ServerInfo.self)
    }

    // MARK: Content

    private static func userText(_ turn: Int, _ rng: inout SplitMix64) -> String {
        if turn % 7 == 0 {
            var lines = ["Please look into the following and tell me what you find:"]
            for _ in 0..<4 { lines.append("- " + SyntheticText.sentence(&rng, words: 8)) }
            lines.append("")
            lines.append(SyntheticText.paragraph(&rng, sentences: 2))
            return lines.joined(separator: "\n")
        }
        return SyntheticText.sentence(&rng, words: 5 + rng.int(8))
    }

    private static func answerMarkdown(_ turn: Int, _ rng: inout SplitMix64) -> String {
        let prose = SyntheticText.paragraph(&rng, sentences: 2)
        switch turn % 6 {
        case 0:
            return [prose, SyntheticText.codeBlock(&rng, lines: 18)].joined(separator: "\n\n")
        case 1:
            return [prose, SyntheticText.tableRows(&rng, rows: 6)].joined(separator: "\n\n")
        case 2:
            return [
                prose,
                "**Screenshot**\n\n![Step \(turn)](screenshots/step-\(turn).png)",
                SyntheticText.bullets(&rng, count: 6),
            ].joined(separator: "\n\n")
        case 3:
            let list =
                "- " + SyntheticText.sentence(&rng, words: 9) + "\n- "
                + SyntheticText.sentence(&rng, words: 7) + "\n\n"
                + SyntheticText.tableRows(&rng, rows: 4, indent: "  ")
            return [prose, list, SyntheticText.paragraph(&rng, sentences: 1)].joined(
                separator: "\n\n")
        case 4:
            return [
                SyntheticText.quote(&rng, lines: 4), prose,
                SyntheticText.codeBlock(&rng, lines: 10),
            ].joined(separator: "\n\n")
        default:
            return [
                prose, SyntheticText.codeBlock(&rng, lines: 24),
                SyntheticText.tableRows(&rng, rows: 4),
            ].joined(separator: "\n\n")
        }
    }

    private static func toolCall(turn: Int, index: Int, _ rng: inout SplitMix64) -> [String: Any] {
        let callId = "call-\(turn)-\(index)"
        let file = "Sources/Perf/File\(turn)x\(index).swift"
        let detail: [String: Any]
        let name: String
        switch (turn + index) % 5 {
        case 0:
            name = "Bash"
            var output: [String] = []
            for line in 0..<(6 + rng.int(8)) {
                output.append("line \(line): " + SyntheticText.sentence(&rng, words: 5))
            }
            detail = [
                "type": "shell", "command": "swift test --filter Suite\(index)",
                "cwd": "/work/repo", "output": output.joined(separator: "\n"), "exitCode": 0,
            ]
        case 1:
            name = "Read"
            detail = [
                "type": "read", "filePath": file,
                "content": "let value\(index) = \(rng.int(100))\nprint(value\(index))",
            ]
        case 2:
            name = "Edit"
            detail = [
                "type": "edit", "filePath": file, "oldString": "let a = 1",
                "newString": "let a = 2",
                "unifiedDiff": "@@ -1,2 +1,2 @@\n-let a = 1\n+let a = 2\n print(a)",
            ]
        case 3:
            name = "Grep"
            detail = [
                "type": "search", "query": "needle\(index)", "toolName": "grep",
                "content": "\(file):3: needle\(index)\n\(file):9: needle\(index)",
                "filePaths": [file], "numFiles": 1, "numMatches": 2,
            ]
        default:
            name = "Write"
            detail = ["type": "write", "filePath": file, "content": "struct Made\(index) {}\n"]
        }
        return [
            "type": "tool_call", "callId": callId, "name": name, "status": "completed",
            "error": NSNull(), "detail": detail,
        ]
    }
}
