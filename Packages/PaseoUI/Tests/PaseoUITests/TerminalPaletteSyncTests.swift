#if canImport(UIKit)
import PaseoProtocol
import Testing

@testable import PaseoUI

/// The palette-ownership state machine that mirrors upstream `resolveTerminalPaletteSync`
/// (`terminal-pane-focus-claim.ts`, d9497fb1e4).
@Suite struct TerminalPaletteSyncTests {
    private func readiness(
        visible: Bool = true, focused: Bool = true, appActive: Bool = true,
        connected: Bool = true
    ) -> TerminalPaletteSync.Readiness {
        TerminalPaletteSync.Readiness(
            isWorkspaceFocused: visible, isPaneFocused: focused,
            isAppActivelyVisible: appActive, isClientReady: true, isConnected: connected)
    }

    private func resolve(
        _ state: TerminalPaletteSync.State, terminal: String = "t1", palette: String = "fg|bg|cur",
        force: Bool = false, supported: Bool = true, readiness: TerminalPaletteSync.Readiness
    ) -> TerminalPaletteSync.Decision {
        TerminalPaletteSync.resolve(
            state: state, terminalKey: terminal, paletteKey: palette, forceClaim: force,
            supportsTerminalPaletteOwnership: supported, readiness: readiness)
    }

    @Test func aFocusedVisibleTerminalClaims() {
        let step = resolve(TerminalPaletteSync.empty, readiness: readiness())
        #expect(step.shouldSend)
        #expect(step.intent == .claim)
        #expect(step.state.claimed)
        #expect(step.state.sentPaletteKey == "fg|bg|cur")
    }

    @Test func anAlreadyClaimedPaletteIsNotSentAgain() {
        let first = resolve(TerminalPaletteSync.empty, readiness: readiness())
        let second = resolve(first.state, readiness: readiness())
        #expect(!second.shouldSend)
        #expect(second.intent == .claim)
    }

    @Test func aThemeChangeClaimsTheNewPalette() {
        let first = resolve(TerminalPaletteSync.empty, readiness: readiness())
        let changed = resolve(first.state, palette: "fg2|bg2|cur2", readiness: readiness())
        #expect(changed.shouldSend)
        #expect(changed.intent == .claim)
        #expect(changed.state.sentPaletteKey == "fg2|bg2|cur2")
    }

    @Test func aForceClaimSendsTheSamePaletteAgain() {
        let first = resolve(TerminalPaletteSync.empty, readiness: readiness())
        let forced = resolve(first.state, force: true, readiness: readiness())
        #expect(forced.shouldSend)
        #expect(forced.intent == .claim)
    }

    @Test func anotherVisibleViewerUpdatesTheTheme() {
        let first = resolve(TerminalPaletteSync.empty, readiness: readiness())
        let background = resolve(
            first.state, palette: "fg2|bg2|cur2",
            readiness: readiness(visible: false, focused: false))
        #expect(background.shouldSend)
        #expect(background.intent == .update)
        #expect(!background.state.claimed)
    }

    @Test func anUnclaimedViewerDoesNotUpdate() {
        let step = resolve(
            TerminalPaletteSync.empty, readiness: readiness(visible: false, focused: false))
        #expect(!step.shouldSend)
        #expect(step.intent == .update)
    }

    @Test func anOldHostNeverReceivesTheMessage() {
        let step = resolve(TerminalPaletteSync.empty, supported: false, readiness: readiness())
        #expect(!step.shouldSend)
        #expect(step.state == TerminalPaletteSync.empty)
    }

    @Test func aDisconnectedViewerNeverReceivesTheMessage() {
        let step = resolve(TerminalPaletteSync.empty, readiness: readiness(connected: false))
        #expect(!step.shouldSend)
        #expect(step.state == TerminalPaletteSync.empty)
    }

    @Test func switchingTerminalsClaimsForTheNewOne() {
        let first = resolve(TerminalPaletteSync.empty, terminal: "t1", readiness: readiness())
        let switched = resolve(first.state, terminal: "t2", readiness: readiness())
        #expect(switched.shouldSend)
        #expect(switched.intent == .claim)
        #expect(switched.state.terminalKey == "t2")
    }
}
#endif
