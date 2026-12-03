#if canImport(UIKit)
import PaseoStore

/// Decides when a terminal pane reports its palette and with which intent, mirroring upstream's
/// `resolveTerminalPaletteSync` (`terminal-pane-focus-claim.ts`, d9497fb1e4).
///
/// Ownership is per terminal: the workspace/pane that is focused and visible claims it (`claim`);
/// another visible viewer follows a theme change with `update`. A palette key that was already
/// sent is not sent again, so theme changes and focus events do not chatter.
enum TerminalPaletteSync {
    struct State: Equatable {
        var terminalKey: String?
        var claimed: Bool
        var sentPaletteKey: String?
    }

    static let empty = State(terminalKey: nil, claimed: false, sentPaletteKey: nil)

    struct Readiness {
        var isWorkspaceFocused: Bool
        var isPaneFocused: Bool
        var isAppActivelyVisible: Bool
        var isClientReady: Bool
        var isConnected: Bool
    }

    struct Decision {
        var state: State
        var shouldSend: Bool
        var intent: TerminalPaletteIntent
    }

    static func resolve(
        state: State, terminalKey: String?, paletteKey: String, forceClaim: Bool,
        supportsTerminalPaletteOwnership: Bool, readiness: Readiness
    ) -> Decision {
        guard supportsTerminalPaletteOwnership, let terminalKey,
            readiness.isClientReady, readiness.isConnected
        else {
            return Decision(state: empty, shouldSend: false, intent: .update)
        }

        let base = state.terminalKey == terminalKey ? state : empty
        let canClaim =
            readiness.isWorkspaceFocused && readiness.isPaneFocused
            && readiness.isAppActivelyVisible

        if canClaim {
            if forceClaim || !base.claimed || base.sentPaletteKey != paletteKey {
                return Decision(
                    state: State(
                        terminalKey: terminalKey, claimed: true, sentPaletteKey: paletteKey),
                    shouldSend: true, intent: .claim)
            }
            return Decision(state: base, shouldSend: false, intent: .claim)
        }

        if readiness.isAppActivelyVisible, base.sentPaletteKey != nil,
            base.sentPaletteKey != paletteKey
        {
            return Decision(
                state: State(terminalKey: terminalKey, claimed: false, sentPaletteKey: paletteKey),
                shouldSend: true, intent: .update)
        }

        return Decision(
            state: State(terminalKey: terminalKey, claimed: false, sentPaletteKey: base.sentPaletteKey),
            shouldSend: false, intent: .update)
    }
}
#endif
