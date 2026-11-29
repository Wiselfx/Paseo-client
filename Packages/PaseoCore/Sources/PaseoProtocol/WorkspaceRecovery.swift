import Foundation

// Workspace recovery: inspect a missing (archived) workspace, then restore or unarchive it.
//
// Source: messages.ts `WorkspaceRecoveryInspectRequestSchema`,
// `WorkspaceRecoveryRestoreRequestSchema`, `WorkspaceRecoveryStateSchema`,
// `WorkspaceRecoveryInspectResponseSchema`, `WorkspaceRecoveryRestoreResponseSchema`.
// Capability gate: `features.workspaceRecovery` (added in v0.1.105).
//
// Forward compatibility: `action` and `reason` are plain strings on the wire, so a newer daemon's
// recovery kinds decode and the app can say it needs a newer client instead of failing the whole
// message. Every nullable field decodes as optional.

/// Source: messages.ts `WorkspaceRecoveryStateSchema` (a discriminated union on `kind`).
public enum WorkspaceRecoveryState: Decodable, Sendable, Equatable {
    case recoverable(Recoverable)
    case unavailable(Unavailable)

    public struct Recoverable: Decodable, Sendable, Equatable {
        public var workspaceId: String
        public var workspaceName: String
        /// `restore` (recreate a deleted worktree) or `unarchive`; newer hosts may send others.
        public var action: String
        public var branch: String?

        public init(workspaceId: String, workspaceName: String, action: String, branch: String?) {
            self.workspaceId = workspaceId
            self.workspaceName = workspaceName
            self.action = action
            self.branch = branch
        }
    }

    public struct Unavailable: Decodable, Sendable, Equatable {
        public var workspaceId: String
        /// A machine reason, e.g. `workspace_directory_missing`; newer hosts may add others.
        public var reason: String
        public var message: String

        public init(workspaceId: String, reason: String, message: String) {
            self.workspaceId = workspaceId
            self.reason = reason
            self.message = message
        }
    }

    private enum CodingKeys: String, CodingKey { case kind }
    private enum Kind: String, Decodable {
        case recoverable
        case unavailable
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .recoverable:
            self = .recoverable(try Recoverable(from: decoder))
        case .unavailable:
            self = .unavailable(try Unavailable(from: decoder))
        }
    }
}

/// Source: messages.ts `WorkspaceRecoveryInspectRequestSchema`,
/// `WorkspaceRecoveryInspectResponseSchema`.
public struct WorkspaceRecoveryInspectRequest: PaseoRequest {
    public static let type = "workspace.recovery.inspect.request"
    public static let responseType = "workspace.recovery.inspect.response"
    public var requestId = ""
    public var workspaceId: String

    public init(workspaceId: String) {
        self.workspaceId = workspaceId
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var state: WorkspaceRecoveryState

        public init(requestId: String, state: WorkspaceRecoveryState) {
            self.requestId = requestId
            self.state = state
        }
    }
}

/// Source: messages.ts `WorkspaceRecoveryRestoreRequestSchema`,
/// `WorkspaceRecoveryRestoreResponseSchema`. The host answers only after the worktree has been
/// recreated, then with `accepted` or a retryable error message. There is no host-advertised
/// deadline: upstream sends this request with `timeout: 0` and waits for the terminal response or
/// a transport disconnect, so the store uses `sendWithoutTimeout` rather than a local bound.
public struct WorkspaceRecoveryRestoreRequest: PaseoRequest {
    public static let type = "workspace.recovery.restore.request"
    public static let responseType = "workspace.recovery.restore.response"
    public var requestId = ""
    public var workspaceId: String

    public init(workspaceId: String) {
        self.workspaceId = workspaceId
    }

    public struct Response: Decodable, Sendable {
        public var requestId: String
        public var workspaceId: String
        public var accepted: Bool
        public var error: String?

        public init(
            requestId: String, workspaceId: String, accepted: Bool, error: String?
        ) {
            self.requestId = requestId
            self.workspaceId = workspaceId
            self.accepted = accepted
            self.error = error
        }
    }
}
