#if canImport(UIKit)
import Foundation
import Observation
import PaseoStore

/// The Files page's workspace-wide name filter. Mirrors upstream's file-explorer filter
/// (`packages/app/src/file-explorer/filter/internal/{model,results}.tsx`,
/// `packages/app/src/command-center/workspace-file-search.ts`):
///
/// - Matches come from anywhere in the workspace, collapsed folders included.
/// - The previous matches stay up while the next query is answered.
/// - "No matching files" is only said once the current query has an answer.
/// - Hidden paths are hidden unless the tree shows hidden files.
/// - A failed query says why instead of showing the matches it still has. A retry keeps the
///   last answered matches up (or shows the spinner when there are none), never "No matching
///   files": a failure does not answer the query.
@MainActor @Observable
final class WorkspaceFileFilter {
    /// One match: the path plus the name and folder its row shows.
    struct Match: Identifiable, Hashable, Sendable {
        let path: String
        let name: String
        /// The folder holding the match; empty at the workspace root.
        let directory: String
        let isDirectory: Bool

        var id: String { path }

        /// The row's plain-value entry, for the same `FileEntryRow` the tree uses.
        var entry: FileExplorerEntry {
            FileExplorerEntry(
                name: name, path: path, kind: isDirectory ? .directory : .file,
                size: 0, modifiedAt: "")
        }
    }

    enum Presentation: Equatable {
        case loading
        case empty
        case results([Match])
        case failed(String)
    }

    /// Upstream's `SEARCH_LIMIT`.
    static let limit = 100
    /// Upstream's `SEARCH_DEBOUNCE_MS`.
    static let debounce = Duration.milliseconds(100)

    /// The field's text. Binding from the page; whitespace alone is not a query.
    var query = ""
    private(set) var entries: [FileSuggestion] = []
    private(set) var answeredQuery: String?
    private(set) var isLoading = false
    private(set) var error: String?
    /// Bumped for every query and every clear: an older answer never overwrites a newer one.
    private var generation = 0

    var isActive: Bool { !Self.normalized(query).isEmpty }

    /// The list to show for the current text.
    func presentation(showHidden: Bool) -> Presentation {
        Self.resolve(
            query: query, entries: entries, answeredQuery: answeredQuery,
            error: error, isLoading: isLoading, showHidden: showHidden)
    }

    /// Back to the tree. The field is cleared, which also cancels the in-flight answer.
    func clear() {
        generation += 1
        query = ""
        reset()
    }

    /// Searches for the current text, debounced like upstream. `debounce: false` is for a
    /// post-rename/delete refresh, which should answer at once.
    func search(using files: WorkspaceFiles, debounce: Bool = true) async {
        let query = Self.normalized(query)
        generation += 1
        let token = generation
        guard !query.isEmpty else {
            reset()
            return
        }
        // A new query drops the last query's failure at once; its matches stay until the answer.
        error = nil
        if debounce {
            try? await Task.sleep(for: Self.debounce)
            guard !Task.isCancelled, token == generation else { return }
        }
        isLoading = true
        do {
            let found = try await files.suggest(
                query, includeFiles: true, includeDirectories: true, limit: Self.limit)
            guard !Task.isCancelled, token == generation else { return }
            entries = found
            answeredQuery = query
            isLoading = false
        } catch {
            guard !Task.isCancelled, token == generation else { return }
            // A failure answers nothing: keep the last answered matches so a retry shows them
            // (or the spinner), and "No matching files" stays reserved for a real empty answer.
            self.error = error.localizedDescription
            isLoading = false
        }
    }

    /// What a filtered list should show. Kept static and pure so the edge cases are testable
    /// without a view or a daemon.
    static func resolve(
        query: String,
        entries: [FileSuggestion],
        answeredQuery: String?,
        error: String?,
        isLoading: Bool,
        showHidden: Bool
    ) -> Presentation {
        if error != nil, !isLoading { return .failed(error ?? "") }
        let matches =
            entries
            .filter { showHidden || !isHidden($0.path) }
            .map {
                Match(
                    path: $0.path,
                    name: WorkspaceFileFormat.lastComponent($0.path),
                    directory: WorkspaceFileFormat.containingDirectory($0.path),
                    isDirectory: $0.isDirectory)
            }
        if !matches.isEmpty { return .results(matches) }
        if answeredQuery == normalized(query) { return .empty }
        return .loading
    }

    /// Upstream `isHiddenExplorerPath`: a dot segment anywhere, never "." or "..".
    static func isHidden(_ path: String) -> Bool {
        path.split(separator: "/").contains {
            $0 != "." && $0 != ".." && $0.hasPrefix(".")
        }
    }

    private func reset() {
        entries = []
        answeredQuery = nil
        isLoading = false
        error = nil
    }

    private static func normalized(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
