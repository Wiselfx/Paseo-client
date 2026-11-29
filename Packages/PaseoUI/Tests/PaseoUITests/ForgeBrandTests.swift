import Testing
@testable import PaseoUI

/// The brand names behind "Open on <forge>" (GT30): all five forges upstream's manifest
/// presents, an absent/empty id reading as GitHub, and an unknown id rendering neutrally.
struct ForgeBrandTests {
    @MainActor @Test func knownForgesKeepBrandCasing() {
        #expect(PROpenOnForgeRow.forgeName("github") == "GitHub")
        #expect(PROpenOnForgeRow.forgeName("gitlab") == "GitLab")
        #expect(PROpenOnForgeRow.forgeName("gitea") == "Gitea")
        #expect(PROpenOnForgeRow.forgeName("forgejo") == "Forgejo")
        #expect(PROpenOnForgeRow.forgeName("codeberg") == "Codeberg")
    }

    @MainActor @Test func matchingIgnoresWireCasing() {
        #expect(PROpenOnForgeRow.forgeName("Forgejo") == "Forgejo")
        #expect(PROpenOnForgeRow.forgeName("GITLAB") == "GitLab")
    }

    @MainActor @Test func absentOrEmptyForgeReadsAsGitHub() {
        #expect(PROpenOnForgeRow.forgeName(nil) == "GitHub")
        #expect(PROpenOnForgeRow.forgeName("") == "GitHub")
    }

    @MainActor @Test func unknownForgeRendersItsRawId() {
        // Upstream's neutral definition keeps the id as-is, never guessing a brand name.
        #expect(PROpenOnForgeRow.forgeName("bitbucket") == "bitbucket")
    }
}
