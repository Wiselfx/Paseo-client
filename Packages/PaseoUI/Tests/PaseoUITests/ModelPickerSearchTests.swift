#if canImport(UIKit)
import Foundation
import PaseoProtocol
import Testing

@testable import PaseoUI

/// Ports of upstream's model search tests (`provider-selection.test.ts`,
/// `model-browser-view.test.ts`), retargeted at `ModelPickerSearch`.
struct ModelPickerSearchTests {
    /// `AgentModelDefinition` has no public initializer, so build rows the way production does: decode.
    private static func rows(_ json: String) throws -> [AgentModelDefinition] {
        try JSONDecoder().decode([AgentModelDefinition].self, from: Data(json.utf8))
    }

    @Test func emptyAndWhitespaceQueriesKeepProviderOrder() throws {
        let models = try Self.rows(
            """
            [
              {"provider":"openai","id":"gpt-5.4","label":"GPT-5.4"},
              {"provider":"openai","id":"gpt-4.1","label":"GPT-4.1"}
            ]
            """)
        #expect(
            ModelPickerSearch.ranked(models, providerLabel: "OpenAI", query: "").map(\.id)
                == ["gpt-5.4", "gpt-4.1"])
        #expect(
            ModelPickerSearch.ranked(models, providerLabel: "OpenAI", query: "  \n ").map(\.id)
                == ["gpt-5.4", "gpt-4.1"])
    }

    @Test func scatteredQueryRanksTheIntendedModelFirst() throws {
        let models = try Self.rows(
            """
            [
              {"provider":"openai","id":"gpt-4.1","label":"GPT-4.1"},
              {"provider":"openai","id":"gpt-5.4","label":"GPT-5.4"},
              {"provider":"google","id":"gemini","label":"Gemini"}
            ]
            """)
        #expect(
            ModelPickerSearch.ranked(models, providerLabel: "OpenAI", query: "gpt54").map(\.id)
                == ["gpt-5.4"])
    }

    @Test func multiTokenQueriesMatchAnyFieldInEitherOrder() throws {
        let models = try Self.rows(
            """
            [
              {
                "provider":"opencode",
                "id":"opencode-zen/kimi-k2.5",
                "label":"Kimi K2.5",
                "description":"OpenCode Zen - kimi"
              }
            ]
            """)
        #expect(
            ModelPickerSearch.ranked(models, providerLabel: "OpenCode", query: "kimi zen").map(\.id)
                == ["opencode-zen/kimi-k2.5"])
        #expect(
            ModelPickerSearch.ranked(models, providerLabel: "OpenCode", query: "zen kimi").map(\.id)
                == ["opencode-zen/kimi-k2.5"])
        #expect(
            ModelPickerSearch.ranked(models, providerLabel: "OpenCode", query: "kimi gemini").isEmpty)
    }

    @Test func providerLabelIsSearchable() throws {
        let models = try Self.rows(
            """
            [
              {"provider":"opencode","id":"kimi-k2.5","label":"Kimi K2.5"},
              {"provider":"opencode","id":"qwen-3","label":"Qwen 3"}
            ]
            """)
        // Neither row's label, id or description says "OpenCode"; only the provider does.
        #expect(
            ModelPickerSearch.ranked(models, providerLabel: "OpenCode", query: "opencode").map(\.id)
                == ["kimi-k2.5", "qwen-3"])
        #expect(
            ModelPickerSearch.ranked(models, providerLabel: nil, query: "opencode").isEmpty)
    }

    @Test func matchQualityOrdersResults() throws {
        let models = try Self.rows(
            """
            [
              {"provider":"p","id":"openpulse","label":"OpenPulse"},
              {"provider":"p","id":"synopus","label":"Synopus"},
              {"provider":"p","id":"opus-5","label":"Opus 5"},
              {"provider":"p","id":"opus","label":"Opus"}
            ]
            """)
        // Exact label, then whole word, then inside-word substring, then subsequence.
        #expect(
            ModelPickerSearch.ranked(models, providerLabel: nil, query: "opus").map(\.id)
                == ["opus", "opus-5", "synopus", "openpulse"])
    }
}
#endif
