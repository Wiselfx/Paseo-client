import Testing

@testable import PaseoUI

/// `DiagnosticsPage.scrubHostDiagnostic`: the daemon's free-text bundle must never show or copy a
/// credential. These fixtures pin the quoted-JSON-key and camelCase-compound cases that the old
/// bare `token:` rule missed.
struct DiagnosticsRedactionTests {
    private func scrub(_ text: String) -> String {
        DiagnosticsPage.scrubHostDiagnostic(text)
    }

    @Test func quotedJSONKeysAreRedacted() {
        let scrubbed = scrub(#"{"token": "abc123", "password": "hunter2"}"#)
        #expect(!scrubbed.contains("abc123"))
        #expect(!scrubbed.contains("hunter2"))
        #expect(scrubbed.contains(#""token": "[redacted]""#))
        #expect(scrubbed.contains(#""password": "[redacted]""#))
    }

    @Test func camelCaseCompoundsAreRedacted() {
        let scrubbed = scrub("accessToken=abc123\nauthToken: def456\napiKey: ghi789")
        #expect(!scrubbed.contains("abc123"))
        #expect(!scrubbed.contains("def456"))
        #expect(!scrubbed.contains("ghi789"))
        #expect(scrubbed.contains("accessToken="))
        #expect(scrubbed.contains("authToken:"))
        #expect(scrubbed.contains("apiKey:"))
    }

    @Test func bearerTokensAreRedacted() {
        let scrubbed = scrub("Authorization: Bearer eyJhbGciOi.payload.sig")
        #expect(!scrubbed.contains("eyJhbGciOi"))
        #expect(scrubbed.contains("Bearer [redacted]"))
    }

    @Test func homeDirectoriesAreShortened() {
        #expect(scrub("/Users/alice/project/file.txt") == "~/project/file.txt")
        #expect(scrub("/home/bob/project") == "~/project")
    }

    @Test func plainNumbersAndWordsAreLeftAlone() {
        #expect(scrub("tokens: 3") == "tokens: 3")
        #expect(scrub("password policy is enforced") == "password policy is enforced")
        #expect(scrub("version 1.2.3") == "version 1.2.3")
    }

    @Test func everyRuleCompiles() {
        // `scrubRules` is built with `try!`: this reading proves the literals are valid, and that
        // the table is non-empty (a silently skipped rule would defeat the report's promise).
        #expect(DiagnosticsPage.scrubRules.count == 3)
    }
}
