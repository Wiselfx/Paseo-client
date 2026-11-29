#if canImport(UIKit)
import PaseoStore
import Testing

@testable import PaseoUI

/// The Files filter's view resolution, mirroring upstream's `resolveFileFilterView`
/// (`packages/app/src/file-explorer/filter/internal/model.test.ts`).
@MainActor
struct WorkspaceFileFilterTests {
    private let entries: [FileSuggestion] = [
        FileSuggestion(path: "data/nested/report.csv", isDirectory: false),
        FileSuggestion(path: "README.md", isDirectory: false),
        FileSuggestion(path: ".github/release", isDirectory: true),
    ]

    private func resolve(
        query: String = "re",
        entries: [FileSuggestion]? = nil,
        answeredQuery: String? = "re",
        error: String? = nil,
        isLoading: Bool = false,
        showHidden: Bool = true
    ) -> WorkspaceFileFilter.Presentation {
        WorkspaceFileFilter.resolve(
            query: query, entries: entries ?? self.entries, answeredQuery: answeredQuery,
            error: error, isLoading: isLoading, showHidden: showHidden)
    }

    @Test func namesEachMatchAndTheFolderItIsInKeepingTheHostsRanking() {
        #expect(
            resolve()
                == .results([
                    .init(
                        path: "data/nested/report.csv", name: "report.csv",
                        directory: "data/nested", isDirectory: false),
                    .init(path: "README.md", name: "README.md", directory: "", isDirectory: false),
                    .init(
                        path: ".github/release", name: "release", directory: ".github",
                        isDirectory: true),
                ]))
    }

    @Test func hidesWhatTheTreeHidesWhenHiddenFilesAreOff() {
        guard case .results(let matches) = resolve(showHidden: false) else {
            Issue.record("expected results")
            return
        }
        #expect(matches.map(\.path) == ["data/nested/report.csv", "README.md"])
    }

    @Test func keepsThePreviousMatchesWhileTheNextQueryIsSearched() {
        guard case .results(let matches) = resolve(query: "repo", isLoading: true) else {
            Issue.record("expected the previous results")
            return
        }
        #expect(matches.count == 3)
    }

    @Test func isLoadingUntilTheCurrentQueryHasAnAnswer() {
        #expect(
            resolve(entries: [], answeredQuery: nil, isLoading: true) == .loading)
        // The previous query matched nothing; that says nothing about this one.
        #expect(resolve(query: "repo", entries: [], answeredQuery: "re") == .loading)
    }

    @Test func isEmptyOnlyWhenTheCurrentQueryMatchedNothingVisible() {
        #expect(resolve(entries: [], answeredQuery: "re") == .empty)
        #expect(
            resolve(
                entries: [FileSuggestion(path: ".github/release", isDirectory: true)],
                showHidden: false)
                == .empty)
    }

    @Test func reportsAFailedRefreshInsteadOfTheMatchesItStillHas() {
        #expect(resolve(error: "Host disconnected") == .failed("Host disconnected"))
        #expect(resolve(query: "repo", error: "Host disconnected") == .failed("Host disconnected"))
        #expect(
            resolve(entries: [], error: "Host disconnected") == .failed("Host disconnected"))

        // A retry in flight keeps them up until it answers.
        guard case .results = resolve(error: "Host disconnected", isLoading: true) else {
            Issue.record("expected results while retrying")
            return
        }
    }

    @Test func hiddenPathsAreDotSegmentsAnywhere() {
        #expect(WorkspaceFileFilter.isHidden(".git/config"))
        #expect(WorkspaceFileFilter.isHidden("src/.build/out"))
        #expect(!WorkspaceFileFilter.isHidden("src/components/file.tsx"))
        #expect(!WorkspaceFileFilter.isHidden(".."))
    }
}
#endif
