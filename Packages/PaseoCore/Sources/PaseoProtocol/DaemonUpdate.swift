import Foundation

// Remote daemon self-update and the status read that proves it happened.
// Source: messages.ts `DaemonUpdateRequestMessageSchema` (:2141),
// `DaemonUpdateResponseSchema` (:7516), `DaemonUpdateProgressMessageSchema` (:7529),
// `DaemonGetStatusRequestSchema` (:1610), `DaemonGetStatusResponseSchema` (:5714).
//
// The update installs the latest published daemon and restarts it through the supervisor.
// Progress arrives as `daemon.update.progress` status messages scoped by the request's own
// `requestId`; the response is sent before the daemon restarts, so success alone does not prove
// the replacement is running. Callers read `daemon.get_status` before and after and compare the
// worker pid and version. The update is gated on `features.daemonSelfUpdate` (:4222); the status
// read requires `features.daemonStatusRpc` (:3866).

// MARK: - Update

/// Installs the latest published daemon and restarts it. Upstream:
/// `packages/client/src/daemon-client-core.ts` `updateDaemon`.
public struct DaemonUpdateRequest: PaseoRequest {
    public static let type = "daemon.update.request"
    public static let responseType = "daemon.update.response"
    /// Upstream uses `settings_daemon_update_<serverId>` so progress events can be matched.
    public var requestId = ""
    public init() {}

    // Source: messages.ts `DaemonUpdateResponseSchema`
    public struct Response: Decodable, Sendable {
        public var requestId: String
        /// False when package installation failed; `error` then explains it.
        public var success: Bool
        public var error: String?
        public var previousVersion: String?
        /// The version the daemon installed; the replacement worker must report the same one.
        public var newVersion: String?

        public init(
            requestId: String, success: Bool, error: String? = nil,
            previousVersion: String? = nil, newVersion: String? = nil
        ) {
            self.requestId = requestId
            self.success = success
            self.error = error
            self.previousVersion = previousVersion
            self.newVersion = newVersion
        }
    }
}

/// One `daemon.update.progress` status message. Upstream scopes it to the client that asked by
/// echoing that request's `requestId`.
public struct DaemonUpdateProgress: Decodable, Sendable {
    public var requestId: String
    public var phase: DaemonUpdatePhase

    public init(requestId: String, phase: DaemonUpdatePhase) {
        self.requestId = requestId
        self.phase = phase
    }
}

/// The phases the daemon reports while updating. `complete` means the package is installed and
/// the daemon is about to restart; the replacement worker is not up yet.
public enum DaemonUpdatePhase: String, Decodable, Sendable, Equatable {
    case starting
    case downloading
    case installing
    case complete
}

// MARK: - Status

/// Reads the running worker's identity. The update flow reads it before the update and polls it
/// until a different pid answers.
public struct DaemonGetStatusRequest: PaseoRequest {
    public static let type = "daemon.get_status.request"
    public static let responseType = "daemon.get_status.response"
    public var requestId = ""
    /// The daemon need not probe provider CLIs when false; every field is still answered.
    public var includeProviders: Bool?

    public init(includeProviders: Bool? = nil) {
        self.includeProviders = includeProviders
    }

    // Source: messages.ts `DaemonGetStatusResponseSchema`
    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var serverId: String
        public var version: String?
        /// The worker process. A restart replaces it, so a changed pid is the replacement signal.
        public var pid: Int

        public init(requestId: String, serverId: String, version: String?, pid: Int) {
            self.requestId = requestId
            self.serverId = serverId
            self.version = version
            self.pid = pid
        }
    }
}

// MARK: - Version comparison

/// Upstream's `isVersionMismatch` (`packages/app/src/desktop/updates/desktop-updates.ts:206-227`):
/// compare trimmed versions with one leading `v` removed. A missing version never mismatches, so
/// an old daemon that reports no version cannot make the update card appear.
public enum DaemonUpdateVersion {
    /// The daemon release this client's parity work tracks (`paseo/main` package version).
    ///
    /// Upstream compares `resolveAppVersion()` against the daemon version because the app and the
    /// daemon ship from one monorepo release, so they are always in lockstep. This iOS client is
    /// versioned independently (its bundle is `0.1.0`), so that comparison would report a mismatch
    /// against every daemon and leave the update card permanently on. Comparing the daemon against
    /// the release it was ported to keeps upstream's intent: a host on an older daemon gets the
    /// card, a host already on this release does not. Bump this alongside the parity target.
    public static let clientDaemonRelease = "0.18.1"

    public static func normalized(_ version: String?) -> String? {
        guard
            let trimmed = version?.trimmingCharacters(in: .whitespacesAndNewlines),
            !trimmed.isEmpty
        else { return nil }
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    public static func isMismatch(app: String?, daemon: String?) -> Bool {
        guard let app = normalized(app), let daemon = normalized(daemon) else { return false }
        return app != daemon
    }
}
