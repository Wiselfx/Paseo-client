import Foundation

/// What `AppModel` should do with the shell after the fleet changes under it (SA47): a connect
/// that merged a saved row away, a removed primary, or a background connect landing after the
/// current host was forgotten.
///
/// Pure and free of `AppModel` so the follow-the-fleet rule is unit-tested without a daemon.
public enum FleetShellDecision: Equatable, Sendable {
    /// The shell renders the fleet's primary already; leave its state alone.
    case keep
    /// The shell's host is gone (or it has none) and the fleet has this primary: render it.
    case switchTo(UUID)
    /// No host remains connected: show the connect screen, exactly as `disconnect()` leaves it.
    case idle
}

extension HostFleet {
    /// Decides whether the shell follows the fleet's primary.
    ///
    /// - `primaryHostID` is `HostFleet.primaryHostID` (`nil` means no connected host: the fleet's
    ///   session map is empty whenever it has no primary).
    /// - `shellHostID` is the saved-host id the shell currently renders, from `AppModel.currentHostID`.
    ///   It is `nil` right after the current host was removed, which must not skip the repair.
    /// - `savedHostIDs` are the rows the caller still has saved. A primary with no saved row cannot
    ///   be followed, because the shell's host context has nothing to show for it.
    nonisolated public static func shellDecision(
        primaryHostID: UUID?, shellHostID: UUID?, savedHostIDs: Set<UUID>
    ) -> FleetShellDecision {
        guard let primaryHostID, savedHostIDs.contains(primaryHostID) else { return .idle }
        return shellHostID == primaryHostID ? .keep : .switchTo(primaryHostID)
    }
}
