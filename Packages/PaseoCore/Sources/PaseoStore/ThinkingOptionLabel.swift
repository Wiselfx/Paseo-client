import Foundation
import PaseoProtocol

/// Upstream `formatThinkingOptionLabel` (`composer/agent-controls/labels.ts`): the display name
/// for a thinking level. A label supplied by the host wins; otherwise the id is split into words.
/// The compact effort ids `xhigh` and `extrahigh` mean upstream's "Extra high", not "Xhigh".
enum ThinkingOptionLabel {
    static func format(_ option: ProviderThinkingOption) -> String {
        format(id: option.id, label: option.label)
    }

    static func format(id: String, label: String? = nil) -> String {
        let trimmed = (label ?? id).trimmingCharacters(in: .whitespacesAndNewlines)
        let compact = trimmed.filter { !$0.isWhitespace && $0 != "_" && $0 != "-" }.lowercased()
        if compact == "xhigh" || compact == "extrahigh" { return "Extra high" }
        let words = spaced(trimmed)
        guard let first = words.first else { return words }
        return first.uppercased() + words.dropFirst().lowercased()
    }

    /// Upstream's `formatLabel`: separators become spaces, camelCase and acronym boundaries split,
    /// then whitespace collapses and trims.
    private static func spaced(_ text: String) -> String {
        var separated: [Character] = []
        var needsSpace = false
        for character in text {
            if character == "_" || character == "-" || character.isWhitespace {
                needsSpace = true
                continue
            }
            if needsSpace, !separated.isEmpty { separated.append(" ") }
            needsSpace = false
            separated.append(character)
        }

        var result = ""
        for (index, character) in separated.enumerated() {
            if index > 0 {
                let previous = separated[index - 1]
                let next = index + 1 < separated.count ? separated[index + 1] : nil
                let lowerToUpper = previous.isLowercase && character.isUppercase
                let acronymBoundary =
                    previous.isUppercase && character.isUppercase && (next?.isLowercase ?? false)
                if lowerToUpper || acronymBoundary { result.append(" ") }
            }
            result.append(character)
        }
        return result
    }
}
