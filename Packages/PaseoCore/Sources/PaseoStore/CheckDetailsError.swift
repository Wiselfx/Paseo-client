import Foundation

/// Why a check-details drill-down could not load. The host's own message wins so the sheet can
/// show what the forge CLI said.
public enum CheckDetailsError: Error, LocalizedError, Sendable, Equatable {
    /// The host advertises no check-details RPC that covers this PR's forge.
    case unsupported
    /// The check has no run id, or the PR has no `repoOwner`/`repoName` to address it with.
    case notAddressable
    /// The daemon answered `success: false`, or returned no details.
    case failed(String)

    public var errorDescription: String? {
        switch self {
        case .unsupported: "This host cannot load check details."
        case .notAddressable: "This check has no detail the host can fetch."
        case .failed(let message): message
        }
    }
}
