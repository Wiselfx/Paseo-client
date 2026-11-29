import Foundation
import PaseoProtocol

/// How a plan reads in history: an open proposal, or the resolution it reached.
/// Upstream `PlanOutcome` (`app/src/components/plan-card.tsx:11`).
public enum PlanOutcome: Sendable, Equatable {
    case pending, approved, rejected, canceled
}

extension ToolCall {
    /// A plan's resolution, from its status and the daemon's `metadata.approved` flag.
    /// Upstream `resolvePlanOutcome` (`app/src/tool-calls/presentation.ts:89-95`).
    ///
    /// The daemon rewrites a rejected plan to `completed` with `approved: false` and keeps a
    /// canceled one `canceled`; a running plan is the pending proposal. One event may carry a
    /// plan detail on a non-plan tool, so callers must check the detail before reading this.
    public var planOutcome: PlanOutcome? {
        if status == .canceled { return .canceled }
        if let approved = metadata?["approved"] {
            switch approved {
            case .bool(let value): return value ? .approved : .rejected
            default: break
            }
        }
        if status == .running { return .pending }
        return nil
    }
}

/// How a tool call reads in a collapsed row: `Bash · ls -la`, `Read · convert.py`.
/// Display decisions live here (testable on Linux), not in views.
public struct ToolCallPresentation: Sendable, Equatable {
    public enum Status: Sendable, Equatable { case running, succeeded, failed, canceled }

    public var title: String
    public var subtitle: String?
    /// SF Symbol name.
    public var symbol: String
    public var status: Status
    /// A plan call's resolution; nil for every other detail and for an unresolved history plan.
    public var planOutcome: PlanOutcome?

    public init(_ call: ToolCall) {
        status = switch call.status {
        case .running: .running
        case .completed: .succeeded
        case .failed: .failed
        case .canceled: .canceled
        case .unknown: .succeeded
        }
        switch call.detail {
        case .shell(let command, _, _, _):
            title = "Shell"; subtitle = Self.firstLine(command); symbol = "terminal"
        case .read(let path, _):
            title = "Read"; subtitle = Self.fileName(path); symbol = "doc.text"
        case .edit(let path, _, _, _):
            title = "Edit"; subtitle = Self.fileName(path); symbol = "pencil"
        case .write(let path, _):
            title = "Write"; subtitle = Self.fileName(path); symbol = "square.and.pencil"
        case .search(let search):
            title = search.toolName == "web_search" ? "Web search" : "Search"
            subtitle = search.query; symbol = search.toolName == "web_search" ? "globe" : "magnifyingglass"
        case .fetch(let url, _, _):
            title = "Fetch"; subtitle = URL(string: url)?.host() ?? url; symbol = "network"
        case .subAgent(let type, let description, _):
            title = type.map { "Agent · \($0)" } ?? "Agent"; subtitle = description; symbol = "person.2"
        case .plainText(let label, let text, _):
            title = label ?? Self.humanize(call.name); subtitle = text.map(Self.firstLine); symbol = "text.alignleft"
        case .plan:
            title = "Plan"; subtitle = nil; symbol = "list.bullet.clipboard"
        case .worktreeSetup(_, let branch, _):
            title = "Worktree setup"; subtitle = branch; symbol = "arrow.triangle.branch"
        case .unknown:
            title = Self.humanize(call.name); subtitle = nil; symbol = "wrench.and.screwdriver"
        }
        if subtitle?.isEmpty == true { subtitle = nil }
        if case .plan = call.detail {
            planOutcome = call.planOutcome
        } else {
            planOutcome = nil
        }
    }

    static func firstLine(_ text: String) -> String {
        let line = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? text
        return line.trimmingCharacters(in: .whitespaces)
    }

    static func fileName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }

    /// `mcp__paseo__list_agents` → `List agents`; `Bash` stays `Bash`.
    static func humanize(_ name: String) -> String {
        let last = name.components(separatedBy: "__").last ?? name
        let spaced = last.replacing("_", with: " ").replacing("-", with: " ")
        guard let first = spaced.first else { return name }
        return first.uppercased() + spaced.dropFirst()
    }
}

extension Turn.WorkGroup {
    /// "2 thoughts, 1 tool call".
    public var summary: String {
        var parts: [String] = []
        if thoughtCount > 0 { parts.append(thoughtCount == 1 ? "1 thought" : "\(thoughtCount) thoughts") }
        if toolCallCount > 0 { parts.append(toolCallCount == 1 ? "1 tool call" : "\(toolCallCount) tool calls") }
        return parts.joined(separator: ", ")
    }
}
