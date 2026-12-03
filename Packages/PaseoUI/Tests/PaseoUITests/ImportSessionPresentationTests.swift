import PaseoStore
import Testing

@testable import PaseoUI

/// bbdc3e326d: first load, all-failed then retry, partial failure and success.
@Suite struct ImportSessionPresentationTests {
    @Test func firstLoadShowsTheFullLoadingState() {
        let presentation = ImportSessionPresentation(
            phase: .loading, sessionCount: 0, errorCount: 0)
        #expect(presentation.state == .firstLoad)
        #expect(!presentation.showsProviderErrors)
        #expect(!presentation.showsRefresh)
        #expect(!presentation.refreshDisabled)
        #expect(!presentation.showsSessions)
        #expect(!presentation.showsEmptyText)
    }

    @Test func allFailedShowsErrorRowsAndAnEnabledRetry() {
        let presentation = ImportSessionPresentation(
            phase: .failed("host down"), sessionCount: 0, errorCount: 2)
        #expect(presentation.state == .content)
        #expect(presentation.showsProviderErrors)
        #expect(presentation.showsRefresh)
        #expect(!presentation.refreshDisabled)
        #expect(!presentation.showsSessions)
        #expect(!presentation.showsEmptyText)
    }

    @Test func aRetryKeepsErrorsVisibleAndDisablesRefresh() {
        let presentation = ImportSessionPresentation(
            phase: .loading, sessionCount: 0, errorCount: 2)
        #expect(presentation.state == .content)
        #expect(presentation.showsProviderErrors, "prior errors stay up during the retry")
        #expect(presentation.showsRefresh)
        #expect(presentation.refreshDisabled, "the button spins and ignores presses")
        #expect(!presentation.showsEmptyText)
    }

    @Test func aPartialFailureShowsErrorsAndSessions() {
        let presentation = ImportSessionPresentation(
            phase: .ready, sessionCount: 3, errorCount: 1)
        #expect(presentation.state == .content)
        #expect(presentation.showsProviderErrors)
        #expect(presentation.showsRefresh)
        #expect(!presentation.refreshDisabled)
        #expect(presentation.showsSessions)
        #expect(!presentation.showsEmptyText)
    }

    @Test func successShowsSessionsAndNoErrors() {
        let presentation = ImportSessionPresentation(
            phase: .ready, sessionCount: 3, errorCount: 0)
        #expect(presentation.state == .content)
        #expect(!presentation.showsProviderErrors)
        #expect(!presentation.showsRefresh)
        #expect(presentation.showsSessions)
        #expect(!presentation.showsEmptyText)
    }

    @Test func aReadyEmptyListingShowsTheEmptyLine() {
        let presentation = ImportSessionPresentation(
            phase: .ready, sessionCount: 0, errorCount: 0)
        #expect(presentation.state == .content)
        #expect(!presentation.showsProviderErrors)
        #expect(!presentation.showsSessions)
        #expect(presentation.showsEmptyText)
    }
}
