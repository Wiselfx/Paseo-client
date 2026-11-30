#if canImport(UIKit)
import Foundation
import PaseoProtocol
import PaseoStore

/// Ranked text search for the model picker, shared by the live agent's model page and the draft's.
///
/// A reduced port of upstream's `scoreTextFields` (`packages/app/src/provider-selection/provider-selection.ts`,
/// `filterAndRankModelRows`): the query is trimmed and lowercased, split on whitespace, and every
/// token must match one of the row's fields — label, id, provider label or description, as
/// upstream's `getModelRowSearchFields`. Rows are ranked by match quality (exact, whole word,
/// prefix, word start, substring, subsequence), then by label, so an exact name leads and a
/// scattered subsequence ("gpt54" for "GPT-5.4") stays reachable.
enum ModelPickerSearch {
    /// The rows that match `query`, best first. An empty or whitespace-only query keeps the
    /// provider's own order untouched. `providerLabel` is the page's provider; like upstream, its
    /// name is searchable even though every row on the page shares it.
    static func ranked(
        _ models: [AgentModelDefinition],
        providerLabel: String?,
        query: String
    ) -> [AgentModelDefinition] {
        let queryTokens = tokens(in: query)
        guard !queryTokens.isEmpty else { return models }
        return models
            .compactMap { model in
                score(model, providerLabel: providerLabel, tokens: queryTokens).map { (model, $0) }
            }
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
                let byLabel = lhs.0.label.localizedStandardCompare(rhs.0.label)
                if byLabel != .orderedSame { return byLabel == .orderedAscending }
                return lhs.0.id < rhs.0.id
            }
            .map { $0.0 }
    }

    /// Profiles that match `query`, best first, for the picker's Profiles section. An empty or
    /// whitespace-only query keeps the stored order. Fields mirror upstream's profile-row search
    /// (name + summary): the name and the provider, model, mode, thinking, notes and prompt the
    /// summary is built from. Source: `model-browser-view.ts` (`filterAndRankProfileRows`).
    static func rankedProfiles(_ profiles: [AgentProfile], query: String) -> [AgentProfile] {
        let queryTokens = tokens(in: query)
        guard !queryTokens.isEmpty else { return profiles }
        return profiles
            .compactMap { profile in
                score(tokens: queryTokens, fields: profileFields(profile)).map { (profile, $0) }
            }
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 < rhs.1 }
                return lhs.0.name.localizedStandardCompare(rhs.0.name) == .orderedAscending
            }
            .map { $0.0 }
    }

    // MARK: Scoring

    /// Lower numbers are better: tier first, then the position and spread of the hit.
    private struct Score: Comparable {
        var tier: Int
        var offset: Int
        var spread: Int

        static func < (lhs: Score, rhs: Score) -> Bool {
            if lhs.tier != rhs.tier { return lhs.tier < rhs.tier }
            if lhs.offset != rhs.offset { return lhs.offset < rhs.offset }
            return lhs.spread < rhs.spread
        }
    }

    /// Tier values follow upstream's order. Exact is handled before the substring walk, so the
    /// substring tiers start at a whole word.
    private enum Tier {
        static let exact = 0
        static let wholeWord = 1
        static let prefix = 2
        static let wordStart = 3
        static let substring = 4
        static let subsequence = 5
    }

    private static func tokens(in query: String) -> [String] {
        query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
    }

    /// Each token's best score across the row's fields, or nil when one token matches nothing.
    private static func score(
        _ model: AgentModelDefinition,
        providerLabel: String?,
        tokens: [String]
    ) -> Score? {
        let fields = [model.label, model.id, providerLabel ?? "", model.description ?? ""]
            .map { $0.lowercased() }
            .filter { !$0.isEmpty }
        return score(tokens: tokens, fields: fields)
    }

    private static func profileFields(_ profile: AgentProfile) -> [String] {
        [
            profile.name, profile.provider, profile.model ?? "", profile.modeId ?? "",
            profile.thinkingOptionId ?? "", profile.notes ?? "", profile.systemPrompt ?? "",
        ]
        .map { $0.lowercased() }
        .filter { !$0.isEmpty }
    }

    /// Each token must match some field; the row's score is the sum of the per-token bests.
    private static func score(tokens: [String], fields: [String]) -> Score? {
        var total = Score(tier: 0, offset: 0, spread: 0)
        for token in tokens {
            var best: Score?
            for field in fields {
                guard let fieldScore = score(token, in: field) else { continue }
                if best.map({ fieldScore < $0 }) ?? true { best = fieldScore }
            }
            guard let best else { return nil }
            total.tier += best.tier
            total.offset += best.offset
            total.spread += best.spread
        }
        return total
    }

    private static func score(_ token: String, in field: String) -> Score? {
        if field == token { return Score(tier: Tier.exact, offset: 0, spread: token.count) }

        var best = substringScore(token, in: field)
        if let subsequence = subsequenceScore(token, in: field),
            best.map({ subsequence < $0 }) ?? true
        {
            best = subsequence
        }
        return best
    }

    /// Walks every occurrence so a later whole-word hit beats an earlier mid-word one.
    private static func substringScore(_ token: String, in field: String) -> Score? {
        var best: Score?
        var searchStart = field.startIndex
        while searchStart < field.endIndex,
            let range = field.range(of: token, range: searchStart..<field.endIndex)
        {
            let offset = field.distance(from: field.startIndex, to: range.lowerBound)
            let startsAtBoundary =
                range.lowerBound == field.startIndex
                || !isWordCharacter(field[field.index(before: range.lowerBound)])
            let endsAtBoundary =
                range.upperBound == field.endIndex
                || !isWordCharacter(field[range.upperBound])
            let tier: Int
            if startsAtBoundary && endsAtBoundary {
                tier = Tier.wholeWord
            } else if offset == 0 {
                tier = Tier.prefix
            } else if startsAtBoundary {
                tier = Tier.wordStart
            } else {
                tier = Tier.substring
            }
            let score = Score(tier: tier, offset: offset, spread: token.count)
            if best.map({ score < $0 }) ?? true { best = score }
            searchStart = field.index(after: range.lowerBound)
        }
        return best
    }

    /// Characters in order inside one whitespace-delimited word, so "gpt54" finds "GPT-5.4" but
    /// "labdes" cannot join words. Punctuation between the matched characters is skipped, as
    /// upstream's matcher does.
    private static func subsequenceScore(_ token: String, in field: String) -> Score? {
        let wanted = Array(token)
        var cursor = field.startIndex
        while cursor < field.endIndex {
            while cursor < field.endIndex, field[cursor].isWhitespace {
                cursor = field.index(after: cursor)
            }
            guard cursor < field.endIndex else { break }

            var queryIndex = 0
            var firstMatch: String.Index?
            var lastMatch: String.Index?
            while cursor < field.endIndex, !field[cursor].isWhitespace, queryIndex < wanted.count {
                if field[cursor] == wanted[queryIndex] {
                    if firstMatch == nil { firstMatch = cursor }
                    lastMatch = cursor
                    queryIndex += 1
                }
                cursor = field.index(after: cursor)
            }
            if queryIndex == wanted.count, let firstMatch, let lastMatch {
                return Score(
                    tier: Tier.subsequence,
                    offset: field.distance(from: field.startIndex, to: firstMatch),
                    spread: field.distance(from: firstMatch, to: lastMatch) + 1)
            }
        }
        return nil
    }

    /// Upstream treats anything outside ASCII letters and digits as a word boundary; Swift's
    /// Unicode-aware check also gives non-Latin labels sensible boundaries.
    private static func isWordCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber
    }
}
#endif
