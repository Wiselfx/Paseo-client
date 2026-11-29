import Foundation

/// Orders the Add provider catalogue the way upstream's `rankProviderCatalog` does: with no
/// query it is alphabetical by title; with a query the pickers' ranked matcher scores each
/// entry's title and id, best match first and ties alphabetical.
///
/// This is a port of `packages/protocol/src/search/text-match.ts` without its optional typo
/// tier: the pickers leave typo tolerance off, so exact, word-boundary, prefix, inside-word and
/// subsequence matches are all this list needs.
public enum ACPProviderCatalogRanking {
    public static func rank(
        _ entries: [ACPProviderCatalogEntry], query: String
    ) -> [ACPProviderCatalogEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return entries.sorted {
                $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
            }
        }
        let scored = entries.compactMap { entry -> (entry: ACPProviderCatalogEntry, score: MatchScore)? in
            guard let score = score(query: trimmed, entry: entry) else { return nil }
            return (entry, score)
        }
        return scored.sorted {
            let order = compare($0.score, $1.score)
            if order != 0 { return order < 0 }
            return $0.entry.title.localizedCaseInsensitiveCompare($1.entry.title) == .orderedAscending
        }.map(\.entry)
    }

    /// Lower is better. Tiers mirror upstream's: exact, whole word, prefix, word start,
    /// substring, subsequence.
    private struct MatchScore {
        var tier: Int
        var offset: Int
        var spread: Int?
    }

    private static func compare(_ a: MatchScore, _ b: MatchScore) -> Int {
        if a.tier != b.tier { return a.tier - b.tier }
        if a.offset != b.offset { return a.offset - b.offset }
        return (a.spread ?? 0) - (b.spread ?? 0)
    }

    private static func score(
        query: String, entry: ACPProviderCatalogEntry
    ) -> MatchScore? {
        let tokens = query.lowercased()
            .split(whereSeparator: { $0.isWhitespace })
            .map(String.init)
        guard !tokens.isEmpty else { return nil }
        var aggregate = MatchScore(tier: 0, offset: 0, spread: 0)
        for token in tokens {
            var best: MatchScore?
            for field in [entry.title, entry.id] {
                guard let score = scoreToken(token, field: field) else { continue }
                if let current = best {
                    if compare(score, current) < 0 { best = score }
                } else {
                    best = score
                }
            }
            guard let tokenScore = best else { return nil }
            aggregate.tier += tokenScore.tier
            aggregate.offset += tokenScore.offset
            aggregate.spread = (aggregate.spread ?? 0) + (tokenScore.spread ?? token.count)
        }
        return aggregate
    }

    private static func scoreToken(_ token: String, field: String) -> MatchScore? {
        let query = Array(token.lowercased())
        let text = Array(field.lowercased())
        guard !query.isEmpty else { return nil }
        if text == query { return MatchScore(tier: 0, offset: 0, spread: nil) }
        if let substring = scoreSubstring(query, text) { return substring }
        return scoreSubsequence(query, text)
    }

    private static func scoreSubstring(
        _ query: [Character], _ text: [Character]
    ) -> MatchScore? {
        guard query.count <= text.count else { return nil }
        var best: MatchScore?
        var position = 0
        while position <= text.count - query.count {
            var found = -1
            var start = position
            while start <= text.count - query.count {
                var matched = 0
                while matched < query.count, text[start + matched] == query[matched] {
                    matched += 1
                }
                if matched == query.count {
                    found = start
                    break
                }
                start += 1
            }
            if found < 0 { break }
            let before: Character? = found > 0 ? text[found - 1] : nil
            let after: Character? = found + query.count < text.count ? text[found + query.count] : nil
            let startsAtBoundary = found == 0 || isWordBoundary(before)
            let endsAtBoundary = isWordBoundary(after)
            let tier: Int
            if startsAtBoundary, endsAtBoundary {
                tier = 1
            } else if found == 0 {
                tier = 2
            } else if startsAtBoundary {
                tier = 3
            } else {
                tier = 4
            }
            let candidate = MatchScore(tier: tier, offset: found, spread: nil)
            if let current = best {
                if compare(candidate, current) < 0 { best = candidate }
            } else {
                best = candidate
            }
            position = found + 1
        }
        return best
    }

    /// Characters in order within one whitespace-delimited word, so `gmni` finds "Gemini".
    private static func scoreSubsequence(
        _ query: [Character], _ text: [Character]
    ) -> MatchScore? {
        var queryIndex = 0
        var first = -1
        var last = -1
        for index in text.indices {
            if text[index].isWhitespace {
                queryIndex = 0
                first = -1
                last = -1
                continue
            }
            guard queryIndex < query.count, text[index] == query[queryIndex] else { continue }
            if first == -1 { first = index }
            last = index
            queryIndex += 1
            if queryIndex == query.count { break }
        }
        guard queryIndex == query.count, first != -1 else { return nil }
        return MatchScore(tier: 5, offset: first, spread: last - first + 1)
    }

    /// Upstream treats a character as a word character only when it is ASCII `[a-z0-9]`; nil
    /// (the string's edge) is a boundary.
    private static func isWordBoundary(_ character: Character?) -> Bool {
        guard let character else { return true }
        return !(character.isASCII && (character.isLetter || character.isNumber))
    }
}
