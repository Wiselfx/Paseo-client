#if canImport(UIKit)
import Foundation
import PaseoStore

/// Auto-merge availability for the open change request, derived from the payload's forge facts.
/// Mirrors upstream `deriveGithubMergeCapability` / `deriveGitlabMergeCapability` and the
/// `canEnablePrAutoMerge` / disarm gates in `packages/app/src/git/policy.ts`.
struct AutoMergeAvailability: Sendable, Hashable {
    /// Auto-merge is already armed on the change request.
    var isEnabled = false
    /// The viewer may arm auto-merge right now.
    var canEnable = false
    /// The viewer may disarm an armed auto-merge.
    var canDisable = false
    /// The merge queue blocks both direct merge and auto-merge (GitHub only).
    var isBlockedByQueue = false
    /// Whether the status carried facts this client knows how to read.
    var hasFacts = false
    /// Methods the forge permits, in menu order. Without facts every method stays visible but
    /// `canEnable` is false, so the items render disabled.
    var allowedMethods = AutoMergeAvailability.allMethods

    /// Menu order, matching upstream's auto-merge action models (squash, merge, rebase).
    static let allMethods: [PullRequestMergeMethod] = [.squash, .merge, .rebase]

    init(status: CheckoutPrStatus? = nil) {
        guard let status, let facts = Self.facts(of: status) else { return }
        let isOpen = status.state.caseInsensitiveCompare("OPEN") == .orderedSame
        let isEligible =
            isOpen && !status.isMerged && status.isDraft != true
            && status.mergeable != .conflicting

        switch facts {
        case .github(let value):
            hasFacts = true
            if case .object? = value["autoMergeRequest"] { isEnabled = true }
            isBlockedByQueue =
                value["isMergeQueueEnabled"]?.boolValue == true
                || value["isInMergeQueue"]?.boolValue == true
            let repository = value["repository"]
            var methods: [PullRequestMergeMethod] = []
            if repository?["squashMergeAllowed"]?.boolValue == true { methods.append(.squash) }
            if repository?["mergeCommitAllowed"]?.boolValue == true { methods.append(.merge) }
            if repository?["rebaseMergeAllowed"]?.boolValue == true { methods.append(.rebase) }
            allowedMethods = methods
            canDisable = value["viewerCanDisableAutoMerge"]?.boolValue == true
            let forgeCanEnable =
                value["mergeStateStatus"]?.stringValue == "BLOCKED"
                && repository?["autoMergeAllowed"]?.boolValue == true
                && value["viewerCanEnableAutoMerge"]?.boolValue == true
            canEnable =
                forgeCanEnable && isEligible && !isEnabled && !isBlockedByQueue
                && !methods.isEmpty
        case .gitlab(let value):
            hasFacts = true
            isEnabled = value["mergeWhenPipelineSucceeds"]?.boolValue == true
            let pipelineStatus = value["pipelineStatus"]?.stringValue
            let hasActivePipeline = pipelineStatus.map(Self.isActivePipelineStatus) ?? false
            allowedMethods = Self.allMethods
            canDisable = isEnabled
            canEnable = isEligible && !isEnabled && hasActivePipeline
        }
    }

    private enum Facts {
        case github(JSONValue)
        case gitlab(JSONValue)
    }

    /// `forgeSpecific` is the modern envelope and wins on a daemon that sends it. The legacy
    /// `github` mirror only ever carries GitHub facts, so it is the fallback there.
    private static func facts(of status: CheckoutPrStatus) -> Facts? {
        let specific = status.forgeSpecific
        switch specific?["forge"]?.stringValue {
        case "gitlab"?:
            return specific.map(Facts.gitlab)
        case "github"?:
            return specific.map(Facts.github)
        default:
            return status.github.map(Facts.github)
        }
    }

    /// Upstream `GITLAB_ACTIVE_PIPELINE_STATUSES`: statuses that are not yet terminal.
    private static let activePipelineStatuses: Set<String> = [
        "created", "waiting_for_resource", "preparing", "pending", "running", "canceling",
        "scheduled",
    ]

    private static func isActivePipelineStatus(_ status: String) -> Bool {
        activePipelineStatuses.contains(status)
    }
}

private extension JSONValue {
    var boolValue: Bool? {
        if case .bool(let value) = self { return value }
        return nil
    }
}
#endif
