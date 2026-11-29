import Foundation

// The git worktrees of a repository, for the New-workspace Existing worktree choice.
//
// Source: messages.ts `CheckoutWorktreeSchema`, `CheckoutWorktreesListRequestSchema`,
// `CheckoutWorktreesListResponseSchema`.
//
// Gated on `server_info.features.checkoutWorktreeList` (added after v0.16.2): older daemons do
// not answer `checkout.worktrees.list.request`. The list holds every worktree `git worktree list`
// reports, whoever created it; Paseo-owned worktrees are only a subset.

/// One git worktree. Source: messages.ts `CheckoutWorktreeSchema`.
public struct CheckoutWorktree: Sendable, Hashable, Decodable, Identifiable {
    public var path: String
    /// `nil` when HEAD is detached.
    public var branchName: String?
    public var head: String?
    /// ISO 8601, with milliseconds (`toISOString()` on the daemon).
    public var createdAt: String
    /// `true` for the worktree that holds the directory the list was requested for.
    public var containsCwd: Bool

    public var id: String { path }

    public init(
        path: String, branchName: String? = nil, head: String? = nil, createdAt: String,
        containsCwd: Bool = false
    ) {
        self.path = path
        self.branchName = branchName
        self.head = head
        self.createdAt = createdAt
        self.containsCwd = containsCwd
    }

    /// The daemon's `toISOString()` carries milliseconds; accept a plain ISO 8601 timestamp too.
    public var createdAtDate: Date? {
        if let date = try? Date(createdAt, strategy: .iso8601) { return date }
        return try? Date(
            createdAt, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }
}

/// Source: messages.ts `CheckoutWorktreesListRequestSchema`, `CheckoutWorktreesListResponseSchema`.
public struct CheckoutWorktreesListRequest: PaseoRequest {
    public static let type = "checkout.worktrees.list.request"
    public static let responseType = "checkout.worktrees.list.response"
    public var requestId = ""
    public var cwd: String

    public init(cwd: String) { self.cwd = cwd }

    public struct Response: Decodable, Sendable {
        public var cwd: String
        public var worktrees: [CheckoutWorktree]
        public var error: CheckoutError?
        public var requestId: String

        public init(
            cwd: String, worktrees: [CheckoutWorktree], error: CheckoutError?, requestId: String
        ) {
            self.cwd = cwd
            self.worktrees = worktrees
            self.error = error
            self.requestId = requestId
        }
    }
}
