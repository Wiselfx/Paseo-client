#if canImport(UIKit)
import PaseoStore

/// What the Import Session sheet shows for the store's state, so first load, retry,
/// partial failure and success are testable without a view (upstream bbdc3e326d).
struct ImportSessionPresentation: Equatable {
    enum State: Equatable {
        /// Nothing has answered yet: the full-screen loading state.
        case firstLoad
        /// Error rows, session rows or the empty line.
        case content
    }

    let state: State
    /// Prior provider errors stay on screen during a retry and are replaced when it settles.
    let showsProviderErrors: Bool
    let showsRefresh: Bool
    /// A retry is in flight: the refresh button shows a spinner and ignores presses.
    let refreshDisabled: Bool
    let showsSessions: Bool
    let showsEmptyText: Bool

    init(phase: ImportSessionStore.Phase, sessionCount: Int, errorCount: Int) {
        let loading = phase == .loading || phase == .idle
        let firstLoad = loading && sessionCount == 0 && errorCount == 0
        state = firstLoad ? .firstLoad : .content
        showsProviderErrors = errorCount > 0 && !firstLoad
        showsRefresh = showsProviderErrors
        refreshDisabled = showsProviderErrors && phase == .loading
        showsSessions = sessionCount > 0
        showsEmptyText = !loading && sessionCount == 0 && errorCount == 0
    }
}
#endif
