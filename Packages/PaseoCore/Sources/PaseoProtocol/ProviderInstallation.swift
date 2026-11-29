import Foundation

// Provider installation and updates: the install and update links, the installed version probe,
// the update check, and the daemon-owned update operation with its progress stream.
//
// Source: messages.ts `ProviderInstallationInspectRequestMessageSchema`,
// `ProviderInstallationCheckUpdatesRequestMessageSchema`,
// `ProviderInstallationUpdateRequestMessageSchema`,
// `ProviderInstallationUpdateSubscribeRequestMessageSchema`,
// `ProviderInstallationInspectionSchema`, `ProviderInstallationSchema`,
// `ProviderInstallationUpdateCheckSchema`, `ProviderInstallationUpdateOutputSchema`,
// `ProviderInstallationUpdateOperationSchema`, `ProviderInstallationUpdateSchema`,
// `ProviderInstallationUpdateProgressMessageSchema` and
// `ProviderInstallationUpdateClearedMessageSchema`.
//
// Gate: `features.providerInstallation` (daemon v0.17.0). Versions and update messages are opaque
// strings the app shows as written; it never parses or compares them.

// MARK: - Inspect

/// Asks the provider whether its CLI is installed and, when it reports one, its version.
/// `refresh` skips the daemon's 30 s result cache.
public struct ProviderInstallationInspectRequest: PaseoRequest {
    public static let type = "provider.installation.inspect.request"
    public static let responseType = "provider.installation.inspect.response"
    public var requestId = ""
    public var provider: String
    /// Skip the daemon's short result cache and ask the provider again.
    public var refresh: Bool?

    public init(provider: String, refresh: Bool = false) {
        self.provider = provider
        self.refresh = refresh ? true : nil
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var provider: String
        /// Null when the provider declares no installation contract.
        public var installation: ProviderInstallation?
        public var error: String?
    }
}

/// The provider's installed state. `version` is opaque and shown as written.
/// Source: messages.ts `ProviderInstallationInspectionSchema`.
public enum ProviderInstallationInspection: Sendable, Hashable, Decodable {
    case installed(version: String?)
    case notInstalled
    case error(String)

    private enum K: String, CodingKey { case status, version, message }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        switch try c.decode(String.self, forKey: .status) {
        case "installed":
            self = .installed(version: try c.decodeIfPresent(String.self, forKey: .version))
        case "not_installed":
            self = .notInstalled
        case "error":
            self = .error(try c.decodeIfPresent(String.self, forKey: .message) ?? "")
        case let other:
            // A newer daemon's status: surface it as a failed check, never throw the whole frame.
            self = .error("Unknown installation status '\(other)'")
        }
    }
}

/// Provider-owned links and the installed state. Source: messages.ts `ProviderInstallationSchema`.
public struct ProviderInstallation: Sendable, Hashable, Decodable {
    public var installUrl: String?
    public var updateUrl: String?
    /// Absent when the provider does not report its installation.
    public var inspection: ProviderInstallationInspection?
    /// True when the provider can run its own update through `provider.installation.update`.
    public var canUpdate: Bool?
}

// MARK: - Update check

/// Asks whether a newer version is available. `refresh` skips the daemon's update-check cache.
public struct ProviderInstallationCheckUpdatesRequest: PaseoRequest {
    public static let type = "provider.installation.check_updates.request"
    public static let responseType = "provider.installation.check_updates.response"
    public var requestId = ""
    public var provider: String
    /// Skip the daemon's update-check cache and ask the provider again.
    public var refresh: Bool?

    public init(provider: String, refresh: Bool = false) {
        self.provider = provider
        self.refresh = refresh ? true : nil
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var provider: String
        /// Null when the provider cannot check for updates.
        public var updateCheck: ProviderInstallationUpdateCheck?
        public var error: String?
    }
}

/// The provider's answer to "is a newer version available". `versions` and `message` are opaque.
/// `error` means the check threw or missed its deadline; it is shown as inconclusive, never as
/// up to date. Source: messages.ts `ProviderInstallationUpdateCheckSchema`.
public enum ProviderInstallationUpdateCheck: Sendable, Hashable, Decodable {
    case current
    case available(versions: [String], message: String?)
    case unknown(message: String?)
    case error(String)

    private enum K: String, CodingKey { case status, versions, message }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        switch try c.decode(String.self, forKey: .status) {
        case "current":
            self = .current
        case "available":
            self = .available(
                versions: try c.decodeIfPresent([String].self, forKey: .versions) ?? [],
                message: try c.decodeIfPresent(String.self, forKey: .message))
        case "unknown":
            self = .unknown(message: try c.decodeIfPresent(String.self, forKey: .message))
        case "error":
            self = .error(try c.decodeIfPresent(String.self, forKey: .message) ?? "")
        case let other:
            self = .unknown(message: "Unknown update status '\(other)'")
        }
    }
}

// MARK: - Update operation

/// One piece of updater output, shown unchanged and in order.
/// Source: messages.ts `ProviderInstallationUpdateOutputSchema`.
public struct ProviderInstallationUpdateOutput: Sendable, Hashable, Decodable {
    /// `stdout`, `stderr` or `message`; open set.
    public var type: String
    public var text: String
}

/// The state of one provider update. Messages are the provider's, shown as written.
/// Source: messages.ts `ProviderInstallationUpdateOperationSchema`.
public enum ProviderInstallationUpdateOperation: Sendable, Hashable, Decodable {
    case running(id: String, startedAt: String)
    case succeeded(id: String, startedAt: String, finishedAt: String, message: String?)
    case failed(id: String, startedAt: String, finishedAt: String, message: String)
    /// A newer daemon's status; treated as settled so the screen stops its progress.
    case unknown(id: String, status: String)

    private enum K: String, CodingKey { case status, id, startedAt, finishedAt, message }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        let status = try c.decode(String.self, forKey: .status)
        let id = try c.decode(String.self, forKey: .id)
        switch status {
        case "running":
            self = .running(
                id: id, startedAt: try c.decodeIfPresent(String.self, forKey: .startedAt) ?? "")
        case "succeeded":
            self = .succeeded(
                id: id,
                startedAt: try c.decodeIfPresent(String.self, forKey: .startedAt) ?? "",
                finishedAt: try c.decodeIfPresent(String.self, forKey: .finishedAt) ?? "",
                message: try c.decodeIfPresent(String.self, forKey: .message))
        case "failed":
            self = .failed(
                id: id,
                startedAt: try c.decodeIfPresent(String.self, forKey: .startedAt) ?? "",
                finishedAt: try c.decodeIfPresent(String.self, forKey: .finishedAt) ?? "",
                message: try c.decodeIfPresent(String.self, forKey: .message) ?? "")
        case let other:
            self = .unknown(id: id, status: other)
        }
    }

    public var id: String {
        switch self {
        case .running(let id, _), .succeeded(let id, _, _, _), .failed(let id, _, _, _),
            .unknown(let id, _):
            return id
        }
    }

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }

    public var isSucceeded: Bool {
        if case .succeeded = self { return true }
        return false
    }

    /// The operation's own message for a settled update, or nil while running.
    public var message: String? {
        switch self {
        case .running, .unknown:
            return nil
        case .succeeded(_, _, _, let message):
            return message
        case .failed(_, _, _, let message):
            return message
        }
    }
}

/// The latest update of a provider since the daemon started, with its retained output.
/// Source: messages.ts `ProviderInstallationUpdateSchema`.
public struct ProviderInstallationUpdate: Sendable, Hashable, Decodable {
    public var operation: ProviderInstallationUpdateOperation
    public var output: [ProviderInstallationUpdateOutput]
    /// True when the oldest output was dropped to stay within the daemon's output limit.
    public var truncated: Bool?

    /// Characters of update output the app keeps, matching what the daemon retains.
    public static let outputLimit = 64 * 1024

    /// Folds a progress frame into the update it belongs to; a new operation starts empty.
    /// Output beyond `outputLimit` characters drops oldest first and marks the update truncated,
    /// so a noisy updater cannot grow the screen's memory while it stays open.
    public static func applying(
        _ progress: ProviderInstallationUpdateProgress,
        to current: ProviderInstallationUpdate?,
        outputLimit: Int = 64 * 1024
    ) -> ProviderInstallationUpdate {
        let sameOperation = current?.operation.id == progress.operation.id
        var output: [ProviderInstallationUpdateOutput] =
            sameOperation ? (current?.output ?? []) : []
        output.append(contentsOf: progress.output)
        var truncated = sameOperation ? (current?.truncated ?? false) : false
        var length = output.reduce(0) { $0 + $1.text.count }
        while length > outputLimit, output.count > 1 {
            length -= output.removeFirst().text.count
            truncated = true
        }
        if let last = output.last, last.text.count > outputLimit {
            output[output.count - 1] = ProviderInstallationUpdateOutput(
                type: last.type, text: String(last.text.suffix(outputLimit)))
            truncated = true
        }
        return ProviderInstallationUpdate(
            operation: progress.operation, output: output, truncated: truncated ? true : nil)
    }
}

/// Starts the provider's own update, or returns the one already running.
/// Source: messages.ts `ProviderInstallationUpdateRequestMessageSchema`.
public struct ProviderInstallationUpdateRequest: PaseoRequest {
    public static let type = "provider.installation.update.request"
    public static let responseType = "provider.installation.update.response"
    public var requestId = ""
    public var provider: String

    public init(provider: String) {
        self.provider = provider
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var provider: String
        /// The update this request started, or the one already running.
        public var update: ProviderInstallationUpdate?
        public var error: String?
    }
}

/// Subscribes to one provider's update progress. Answered with the current update, then progress
/// and cleared frames for the operation. Source:
/// messages.ts `ProviderInstallationUpdateSubscribeRequestMessageSchema`.
public struct ProviderInstallationUpdateSubscribeRequest: PaseoRequest {
    public static let type = "provider.installation.update.subscribe.request"
    public static let responseType = "provider.installation.update.subscribe.response"
    public var requestId = ""
    public var provider: String

    public init(provider: String) {
        self.provider = provider
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var provider: String
        public var subscriptionId: String?
        /// Null when the provider has not been updated since the daemon started.
        public var update: ProviderInstallationUpdate?
        public var error: String?
    }
}

/// Sent to subscribers when an update starts, reports output or finishes. `output` holds only the
/// entries new since the previous progress for `operation.id`.
/// Source: messages.ts `ProviderInstallationUpdateProgressMessageSchema`.
public struct ProviderInstallationUpdateProgress: Decodable, Sendable {
    public var subscriptionId: String?
    public var provider: String
    public var operation: ProviderInstallationUpdateOperation
    public var output: [ProviderInstallationUpdateOutput]
}

/// Sent to subscribers when a refresh of the provider drops the failed update `operationId`, so
/// the provider has no current update.
/// Source: messages.ts `ProviderInstallationUpdateClearedMessageSchema`.
public struct ProviderInstallationUpdateCleared: Decodable, Sendable {
    public var subscriptionId: String?
    public var provider: String
    public var operationId: String
}
