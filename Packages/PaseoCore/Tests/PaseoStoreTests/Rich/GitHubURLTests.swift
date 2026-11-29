import Foundation
import Testing

@testable import PaseoStore

// G9 C7: GitHub URL parsing for PR/issue/commit/run/repo links.
struct GitHubURLTests {
    @Test("repo root and tree/blob degrade to the repo")
    func repoRoot() {
        #expect(GitHubURL.parse("https://github.com/getpaseo/paseo")?.kind == .repo)
        #expect(
            GitHubURL.parse("https://github.com/getpaseo/paseo/tree/main/docs")?.kind == .repo)
        #expect(GitHubURL.parse("https://github.com/getpaseo/paseo.git")?.slug == "getpaseo/paseo")
    }

    @Test("pull and issue numbers")
    func numbers() {
        #expect(
            GitHubURL.parse("https://github.com/getpaseo/paseo/pull/42")?.kind == .pull(number: 42))
        #expect(
            GitHubURL.parse("https://github.com/getpaseo/paseo/issues/7/files")?.kind
                == .issue(number: 7))
        // A bare /pulls list is the repo, not a number.
        #expect(GitHubURL.parse("https://github.com/getpaseo/paseo/pulls")?.kind == .repo)
    }

    @Test("commit sha and actions run")
    func commitAndRun() {
        #expect(
            GitHubURL.parse("https://github.com/getpaseo/paseo/commit/abc1234")?.kind
                == .commit(sha: "abc1234"))
        #expect(
            GitHubURL.parse("https://github.com/getpaseo/paseo/actions/runs/987654321")?.kind
                == .actionsRun(id: "987654321"))
    }

    @Test("query strings, fragments and case do not matter")
    func noiseIgnored() {
        #expect(
            GitHubURL.parse("https://github.com/GetPaseo/Paseo/pull/42?diff=split#r1")?.slug
                == "GetPaseo/Paseo")
    }

    @Test("non-GitHub and malformed URLs yield nil")
    func rejectsOthers() {
        #expect(GitHubURL.parse("https://example.com/getpaseo/paseo/pull/1") == nil)
        #expect(GitHubURL.parse("https://github.com/onlyowner") == nil)
        #expect(GitHubURL.parse("not a url") == nil)
        #expect(GitHubURL.parse("") == nil)
    }

    // MARK: - Forge shorthand (CH29)

    @Test("origin remotes resolve to owner/repo")
    func repositoryFromRemote() {
        #expect(
            GitHubURL.repositoryName(fromRemote: "git@github.com:getpaseo/paseo.git")
                == "getpaseo/paseo")
        #expect(
            GitHubURL.repositoryName(fromRemote: "https://github.com/getpaseo/paseo.git")
                == "getpaseo/paseo")
        #expect(
            GitHubURL.repositoryName(fromRemote: "ssh://git@github.com/getpaseo/paseo")
                == "getpaseo/paseo")
        // A scheme's authority may carry a port: it is not part of the repository path.
        #expect(
            GitHubURL.repositoryName(fromRemote: "ssh://git@github.com:22/getpaseo/paseo.git")
                == "getpaseo/paseo")
        #expect(
            GitHubURL.repositoryName(fromRemote: "https://github.com:443/getpaseo/paseo")
                == "getpaseo/paseo")
        #expect(GitHubURL.repositoryName(fromRemote: "/tmp/fixture-remote.git") == nil)
        #expect(GitHubURL.repositoryName(fromRemote: "git@gitlab.com:g/p.git") == nil)
        #expect(GitHubURL.repositoryName(fromRemote: "git@github.com:../x.git") == nil)
        #expect(GitHubURL.repositoryName(fromRemote: "") == nil)
    }

    @Test("shorthand builds the issues URL, cross-repo on the same host")
    func referenceURL() {
        let remote = "git@github.com:getpaseo/paseo.git"
        #expect(
            GitHubURL.referenceURL(remote: remote, number: 12)
                == "https://github.com/getpaseo/paseo/issues/12")
        #expect(
            GitHubURL.referenceURL(remote: remote, repository: "acme/tools", number: 4)
                == "https://github.com/acme/tools/issues/4")
        // GitHub redirects an issue number that is a pull request.
        #expect(
            GitHubURL.referenceURL(remote: "https://github.com/GetPaseo/Paseo", number: 1)
                == "https://github.com/GetPaseo/Paseo/issues/1")
    }

    @Test("shorthand rejects non-positive numbers and unsafe repositories")
    func referenceURLRejects() {
        let remote = "git@github.com:getpaseo/paseo.git"
        #expect(GitHubURL.referenceURL(remote: remote, number: 0) == nil)
        #expect(GitHubURL.referenceURL(remote: remote, repository: "../escape", number: 12) == nil)
        #expect(GitHubURL.referenceURL(remote: "/tmp/repo.git", number: 12) == nil)
        // A malformed remote never feeds its path into the URL.
        #expect(GitHubURL.referenceURL(remote: "git@github.com:../x.git", number: 3) == nil)
    }
}
