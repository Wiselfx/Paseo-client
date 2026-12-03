#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// The states the waiting line shows while the turn runs (`docs/research/08-dsh-live-observation.md`
/// §3.1): the fixed set the copy names, plus the model's own words — a started file call fills
/// `{file}`, a shell call contributes a short verb-first label read off its command line
/// (`ClaudeActivityLabel`), and reasoning contributes the clause the model is on. Whatever the
/// source, `text` is one short line: at most `ClaudeActivityLabel.maxLength` characters.
enum ClaudeActivity: Hashable {
    case thinking
    case writing
    case preparingToolCall
    case runningTools
    case reading(String)
    case editing(String)
    case writingFile(String)
    /// The model's own words — a shell call's short label or a reasoning clause.
    case model(String)

    /// The line shown: collapsed to one line and capped, whatever the source held.
    var text: String {
        let line = switch self {
        case .thinking: "Thinking…"
        case .writing: "Writing…"
        case .preparingToolCall: "Preparing a tool call…"
        case .runningTools: "Running tools…"
        case .reading(let file): "Reading \(ClaudeActivityLabel.shortName(file))"
        case .editing(let file): "Editing \(ClaudeActivityLabel.shortName(file))"
        case .writingFile(let file): "Writing \(ClaudeActivityLabel.shortName(file))"
        case .model(let words): words
        }
        return ClaudeActivityLabel.clamp(line)
    }

    /// The call's own words may not be lost to the standing wording lock: they wait for it and
    /// are written at the first tick that finds it expired.
    var isCallOwnWords: Bool {
        switch self {
        case .reading, .editing, .writingFile, .model: true
        default: false
        }
    }

    /// Which state to show, read off the open turn's newest block.
    static func current(for turn: Turn) -> ClaudeActivity {
        guard let segment = turn.segments.last else { return .thinking }
        switch segment {
        case .work(let group):
            guard let row = group.rows.last else { return .thinking }
            switch row.item {
            case .reasoning(let reasoning):
                if let clause = ClaudeReasoningClause.extract(from: reasoning.text) {
                    return .model(ClaudeActivityLabel.clamp(clause))
                }
                return .thinking
            case .toolCall(let call): return forToolCall(call)
            default: return .thinking
            }
        case .prose, .todo, .notice:
            return .writing
        }
    }

    /// True when the newest block is reasoning — the case where a previously read clause is held
    /// across the gaps between clauses (`wait-state.ts`: the model's own clause is held).
    static func reasoningIsNewest(_ turn: Turn) -> Bool {
        guard case .work(let group) = turn.segments.last, let row = group.rows.last else { return false }
        if case .reasoning = row.item { return true }
        return false
    }

    static func forToolCall(_ call: ToolCall) -> ClaudeActivity {
        switch call.detail {
        case .read(let path, _):
            return .reading(fileName(path))
        case .edit(let path, _, _, _):
            return .editing(fileName(path))
        case .write(let path, _):
            return .writingFile(fileName(path))
        case .shell(let command, _, _, _):
            // Never the command line: a verb and at most a short target (`Searching src`).
            guard let label = ClaudeActivityLabel.shell(command) else { return .runningTools }
            return .model(label)
        case .unknown:
            return call.status == .running ? .preparingToolCall : .runningTools
        default:
            return .runningTools
        }
    }

    static func firstLine(_ text: String) -> String {
        let line = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? text
        return line.trimmingCharacters(in: .whitespaces)
    }

    static func fileName(_ path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}
extension Turn {
    /// Changes whenever the turn produces new readable content, so the status line can tell how
    /// long the model has been silent.
    var claudeActivityKey: String {
        guard let segment = segments.last else { return "\(id):empty" }
        switch segment {
        case .work(let group):
            guard let row = group.rows.last else { return "\(id):work-empty" }
            return "\(id):\(row.id):\(claudeTextLength(row.item))"
        case .prose(let row), .todo(let row), .notice(let row):
            return "\(id):\(row.id):\(claudeTextLength(row.item))"
        }
    }

    private func claudeTextLength(_ item: TimelineItem) -> Int {
        switch item {
        // UTF-8 length is O(1) on native strings; the grapheme count walks the whole text and
        // would run on every streamed chunk.
        case .reasoning(let reasoning): return reasoning.text.utf8.count
        case .assistantMessage(let message): return message.text.utf8.count
        case .toolCall(let call):
            // A running command's output is new content too: its growth keeps the silence clock
            // from declaring "No response yet" while the tool is plainly working.
            if call.status == .running, case .shell(_, _, let output, _) = call.detail {
                return output?.utf8.count ?? 0
            }
            return call.status.isTerminal ? 1 : 0
        case .todo(let list): return list.items.count
        case .error(let message): return message.count
        case .notification(_, let message): return message.count
        case .compaction(let status, _, _): return status.count
        case .providerSwitch(let marker): return marker.toProvider.count
        case .unknown(let type, _): return type.count
        case .userMessage(let message): return message.text.utf8.count
        }
    }
}
extension AnyTransition {
    static var claudeWordEntrance: AnyTransition {
        .modifier(
            active: ClaudeBlurSwap(blur: 2, y: 6, alpha: 0),
            identity: ClaudeBlurSwap(blur: 0, y: 0, alpha: 1))
    }

    static var claudeWordExit: AnyTransition {
        .modifier(
            active: ClaudeBlurSwap(blur: 2, y: -4, alpha: 0),
            identity: ClaudeBlurSwap(blur: 0, y: 0, alpha: 1))
    }
}
#endif
