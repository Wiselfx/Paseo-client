import Testing

@testable import PaseoStore

/// CP14: the pasted-URL extractor behind composer auto-attach, ported from upstream
/// `packages/app/src/git/forge-refs.test.ts`.
@Suite struct ForgeRefExtractorTests {
    @Test(arguments: [
        (
            "git@github.com:getpaseo/paseo.git",
            "https://github.com/getpaseo/paseo/pull/994/files?diff=split#discussion_r123",
            ForgeRef.Kind.changeRequest, 994
        ),
        (
            "https://github.com/getpaseo/paseo.git",
            "https://github.com/getpaseo/paseo/issues/456",
            ForgeRef.Kind.issue, 456
        ),
        (
            "git@gitlab.com:group/subgroup/project.git",
            "https://gitlab.com/group/subgroup/project/-/merge_requests/73/diffs",
            ForgeRef.Kind.changeRequest, 73
        ),
        (
            "https://gitlab.com/group/project.git",
            "https://gitlab.com/group/project/-/issues/19#note_1",
            ForgeRef.Kind.issue, 19
        ),
        (
            "ssh://git@git.example.com/acme/project.git",
            "https://git.example.com/acme/project/pulls/31/files",
            ForgeRef.Kind.changeRequest, 31
        ),
        (
            "git@forgejo.example.com:acme/project.git",
            "https://forgejo.example.com/acme/project/issues/27",
            ForgeRef.Kind.issue, 27
        ),
        (
            "git@codeberg.org:acme/project.git",
            "https://codeberg.org/acme/project/pulls/8",
            ForgeRef.Kind.changeRequest, 8
        ),
    ])
    func parsesMatchingURLs(remote: String, text: String, kind: ForgeRef.Kind, number: Int) {
        #expect(
            ForgeRefExtractor.extractForgeRefs(from: text, remoteUrl: remote)
                == [ForgeRef(kind: kind, number: number)])
    }

    @Test func canonicalizesCloudSSHAliasToItsWebHost() {
        let refs = ForgeRefExtractor.extractForgeRefs(
            from: "https://github.com/getpaseo/paseo/pull/994",
            remoteUrl: "ssh://git@ssh.github.com/getpaseo/paseo.git")

        #expect(refs == [ForgeRef(kind: .changeRequest, number: 994)])
    }

    @Test func ignoresAnotherHostRepositoryAndMalformedID() {
        let remote = "git@gitlab.com:group/project.git"

        #expect(
            ForgeRefExtractor.extractForgeRefs(
                from: "https://other.example/group/project/-/merge_requests/1",
                remoteUrl: remote
            ).isEmpty)
        #expect(
            ForgeRefExtractor.extractForgeRefs(
                from: "https://gitlab.com/group/other/-/merge_requests/1", remoteUrl: remote
            ).isEmpty)
        #expect(
            ForgeRefExtractor.extractForgeRefs(
                from: "https://gitlab.com/group/project/-/merge_requests/1oops",
                remoteUrl: remote
            ).isEmpty)
    }

    @Test func rejectsZeroNegativeAndOverflowingNumbers() {
        let remote = "git@github.com:acme/paseo.git"

        for number in ["0", "-1", "99999999999999999999999"] {
            #expect(
                ForgeRefExtractor.extractForgeRefs(
                    from: "https://github.com/acme/paseo/issues/\(number)", remoteUrl: remote
                ).isEmpty)
        }
    }

    @Test func doesNotApplyAnotherForgesGrammarToAKnownCloudHost() {
        #expect(
            ForgeRefExtractor.extractForgeRefs(
                from: "https://github.com/getpaseo/paseo/pulls/31",
                remoteUrl: "git@github.com:getpaseo/paseo.git"
            ).isEmpty)
        #expect(
            ForgeRefExtractor.extractForgeRefs(
                from: "https://gitlab.com/group/project/pull/31",
                remoteUrl: "git@gitlab.com:group/project.git"
            ).isEmpty)
    }

    @Test func extractsInTextOrderAndDeduplicates() {
        let text = """
            [MR](https://gitlab.com/group/project/-/merge_requests/12/diffs).
            https://gitlab.com/group/project/-/issues/34#note_1,
            https://gitlab.com/group/project/-/merge_requests/12
            https://gitlab.com/group/other/-/issues/99
            """

        #expect(
            ForgeRefExtractor.extractForgeRefs(
                from: text, remoteUrl: "git@gitlab.com:group/project.git")
                == [
                    ForgeRef(kind: .changeRequest, number: 12),
                    ForgeRef(kind: .issue, number: 34),
                ])
    }

    @Test func stripsOnlyTrailingSentencePunctuation() {
        let refs = ForgeRefExtractor.extractForgeRefs(
            from: "Review https://github.com/acme/paseo/pull/7, then https://github.com/acme/paseo/issues/8.",
            remoteUrl: "git@github.com:acme/paseo.git")

        #expect(
            refs == [
                ForgeRef(kind: .changeRequest, number: 7),
                ForgeRef(kind: .issue, number: 8),
            ])
    }

    @Test func matchesTheRepositoryPathCaseInsensitively() {
        let refs = ForgeRefExtractor.extractForgeRefs(
            from: "https://github.com/Acme/Paseo/pull/5",
            remoteUrl: "git@github.com:acme/paseo.git")

        #expect(refs == [ForgeRef(kind: .changeRequest, number: 5)])
    }

    @Test func returnsNoReferencesWithoutTextOrAValidRemote() {
        #expect(
            ForgeRefExtractor.extractForgeRefs(
                from: "", remoteUrl: "git@github.com:getpaseo/paseo.git"
            ).isEmpty)
        #expect(
            ForgeRefExtractor.extractForgeRefs(
                from: "https://github.com/getpaseo/paseo/pull/1", remoteUrl: nil
            ).isEmpty)
        #expect(
            ForgeRefExtractor.extractForgeRefs(
                from: "https://github.com/getpaseo/paseo/pull/1", remoteUrl: "not a remote"
            ).isEmpty)
    }
}
