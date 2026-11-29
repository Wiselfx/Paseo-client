#if canImport(UIKit)
import Foundation

/// How the status line's phrase is made short. The row it sits in is in the transcript, where a
/// height change after layout is scroll jank, so the phrase is always one short line:
///
/// - a shell call is a verb and at most a short target (`Searching src`, `Running git status`),
///   never its command line;
/// - a file name keeps its head and its extension (`Reading ClaudeLiveSt…ne.swift`);
/// - anything else, such as the model's own clause, is collapsed to one line and cut at a word.
///
/// The view adds `lineLimit(1)` with tail truncation for the width, so this cap is about reading
/// well, not about fitting: upstream's working indicator (`packages/app/src/agent-stream/turn-footer.tsx`)
/// shows no phrase at all, and its tool badges show a verb plus one secondary label on a single
/// line (`message.tsx`, `numberOfLines={1}`), with no character cap of their own.
enum ClaudeActivityLabel {
    /// The longest phrase, in characters, ellipsis included.
    static let maxLength = 44
    /// The longest file name shown; longer ones are cut in the middle.
    static let maxNameLength = 26
    /// The longest word of a command shown as a target or sub-command.
    private static let maxTargetLength = 24

    // MARK: One short line

    /// `text` on one line of at most `maxLength` characters, cut at a word where a word boundary
    /// leaves most of it, with a trailing `…`. Text already short enough is returned collapsed only.
    static func clamp(_ text: String, to limit: Int = maxLength) -> String {
        // Reading `limit * 4` characters is plenty to find the cut; the rest may be megabytes.
        let head = text.prefix(limit * 4)
        let collapsed = head.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).joined(separator: " ")
        guard collapsed.count > limit else { return collapsed }
        var cut = String(collapsed.prefix(limit - 1))
        if let space = cut.lastIndex(of: " "), cut.distance(from: cut.startIndex, to: space) >= limit * 6 / 10 {
            cut = String(cut[..<space])
        }
        let trimmed = cut.trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        return trimmed + "…"
    }

    /// A file's name for the line: cut in the middle when long, so its start and its extension stay.
    static func shortName(_ name: String) -> String {
        let name = name.filter { !$0.isNewline }
        guard name.count > maxNameLength else { return name }
        let tail = min(10, maxNameLength / 3)
        let head = maxNameLength - tail - 1
        return String(name.prefix(head)) + "…" + String(name.suffix(tail))
    }

    // MARK: A shell call

    /// The verb-first label for a shell command, or nil where nothing in it is readable.
    static func shell(_ command: String) -> String? {
        let words = segmentWords(of: command)
        guard let first = words.first else { return nil }
        let program = baseName(first)
        guard !program.isEmpty else { return nil }
        let arguments = Array(words.dropFirst())
        let plain = arguments.filter { !$0.hasPrefix("-") }

        switch program {
        case "grep", "egrep", "fgrep", "rg", "ag", "ack":
            // The first plain argument is the pattern; a path, if there is one, comes after it.
            return phrase("Searching", target: plain.dropFirst().last)
        case "find", "fd", "locate":
            return phrase("Searching", target: plain.first)
        case "ls", "tree", "du":
            return phrase("Listing", target: plain.last)
        case "cat", "head", "tail", "less", "more", "bat", "wc", "nl":
            return phrase("Reading", target: plain.last)
        case "sed", "awk":
            return phrase("Reading", target: plain.dropFirst().last)
        default:
            return "Running " + ([program] + subcommands(of: program, plain)).joined(separator: " ")
        }
    }

    /// `git status`, `npm run build`, `cargo test`: the sub-command a launcher is run with.
    private static func subcommands(of program: String, _ plain: [String]) -> [String] {
        let launchers: Set<String> = [
            "git", "gh", "npm", "npx", "pnpm", "yarn", "bun", "cargo", "swift", "xcodebuild", "make",
            "docker", "kubectl", "brew", "pip", "pip3", "go", "gradle", "rake", "bundle", "pod",
        ]
        guard launchers.contains(program), let sub = plain.first, isWord(sub) else { return [] }
        if sub == "run", plain.count > 1, isWord(plain[1]) { return [sub, plain[1]] }
        return [sub]
    }

    private static func phrase(_ verb: String, target: String?) -> String {
        guard let target, let name = pathName(target) else { return verb }
        return "\(verb) \(shortName(name))"
    }

    /// A path-like word's last component, or nil for a pattern, glob, substitution or quoted piece.
    private static func pathName(_ word: String) -> String? {
        // A quote means the word is a piece of a quoted string, a pattern and not a path.
        let rejected = CharacterSet(charactersIn: "\"'`*?$(){}[]|<>&;\\ !^")
        guard !word.isEmpty, word.count <= 200, word.rangeOfCharacter(from: rejected) == nil else { return nil }
        let name = baseName(word)
        return name.isEmpty || name == "." || name == ".." ? nil : name
    }

    private static func isWord(_ word: String) -> Bool {
        word.count <= maxTargetLength
            && word.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == ":" || $0 == "_") }
    }

    private static func baseName(_ word: String) -> String {
        let unquoted = word.trimmingCharacters(in: CharacterSet(charactersIn: "\"'`"))
        return unquoted.split(separator: "/").last.map(String.init) ?? unquoted
    }

    /// The words of the command that does the work in the first line: the segments of a chain
    /// (`&&`, `||`, `;`, `|`) that only set the scene (`cd`, `export`) are skipped, and so are
    /// environment assignments and wrappers such as `sudo` at the start of the one chosen.
    private static func segmentWords(of command: String) -> [String] {
        let line = ClaudeActivity.firstLine(String(command.prefix(2_000)))
        let scene: Set<String> = ["cd", "export", "set", "source", ".", "unset", "pushd", "popd", "true"]
        let wrappers: Set<String> = ["sudo", "env", "time", "nohup", "command", "exec", "nice"]
        var fallback: [String] = []
        for segment in segments(of: line) where !segment.isEmpty {
            var rest = segment[...]
            while let head = rest.first, wrappers.contains(baseName(head)) || isAssignment(head) {
                rest = rest.dropFirst()
            }
            guard let head = rest.first else { continue }
            if fallback.isEmpty { fallback = Array(rest) }
            if !scene.contains(baseName(head)) { return Array(rest) }
        }
        return fallback
    }

    /// The line cut into the words of each command in a chain. A quoted string stays one word (its
    /// quotes kept, so it is never taken for a path) and a `|`, `&` or `;` inside one separates nothing.
    private static func segments(of line: String) -> [[String]] {
        var segments: [[String]] = []
        var words: [String] = []
        var word = ""
        var quote: Character?
        func endWord() {
            if !word.isEmpty { words.append(word) }
            word = ""
        }
        func endSegment() {
            endWord()
            segments.append(words)
            words = []
        }
        for char in line {
            if let open = quote {
                word.append(char)
                if char == open { quote = nil }
            } else if char == "\"" || char == "'" {
                quote = char
                word.append(char)
            } else if char == "&" || char == "|" || char == ";" {
                endSegment()
            } else if char.isWhitespace {
                endWord()
            } else {
                word.append(char)
            }
        }
        endSegment()
        return segments
    }

    private static func isAssignment(_ word: String) -> Bool {
        guard let equals = word.firstIndex(of: "="), equals != word.startIndex else { return false }
        return word[..<equals].allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" }
    }
}
#endif
