import Foundation
import Observation
import PaseoKit
import PaseoProtocol

/// The git state of one open workspace: branch, dirty/ahead-behind, the PR badge, the working
/// diff, and commit/push.
///
/// Owned by `HostSession` (one store per open workspace). The diff uses the legacy JSON
/// `subscribe_checkout_diff_request` pipeline because it works on every daemon; `close()`
/// releases the subscription.
///
/// IMPLEMENTATION TICKET: docs/tickets/T7-workspaces-git.md
@MainActor @Observable
public final class CheckoutStore: Identifiable {
    public nonisolated let workspaceId: String
    public nonisolated var id: String { workspaceId }
    /// The directory all git and file RPCs use.
    public nonisolated let cwd: String
    /// Files in this workspace (list/read).
    public let files: WorkspaceFiles
    public private(set) var workspace: WorkspaceDescriptor

    public enum LoadPhase: Sendable, Equatable {
        case loading
        case ready
        case failed(String)
    }

    public enum DiffPhase: Sendable, Equatable {
        case idle
        case loading
        case ready
        case failed(String)
    }

    public private(set) var phase: LoadPhase = .loading
    public private(set) var status: CheckoutStatus?
    public private(set) var statusError: String?
    public private(set) var diff: CheckoutDiff?
    public private(set) var diffPhase: DiffPhase = .idle
    public private(set) var diffError: String?
    public private(set) var prStatus: CheckoutPrStatus?
    /// The forge CLI auth state from the same payload (`cli_missing`, `unauthenticated`, …).
    public private(set) var prAuthState: ForgeAuthState?
    /// The forge id from the same payload. Present without a PR (e.g. `cli_missing`), so the
    /// setup callout can name the right CLI; nil on daemons that never send one.
    public private(set) var prForge: String?
    public private(set) var prStatusError: String?
    /// Last failed commit/push/refresh/diff action.
    public private(set) var actionError: String?
    public private(set) var isCommitting = false
    public private(set) var isPushing = false
    public private(set) var isRefreshing = false

    // Capability flags, computed once per `server_info`.
    public private(set) var supportsDiffAll = false
    public private(set) var supportsOwnedSubscriptions = false
    public private(set) var supportsRefresh = false
    /// `features.forgeCheckDetails`: the forge-neutral check-details RPC.
    public private(set) var supportsForgeCheckDetails = false
    /// `features.githubCheckDetails` (legacy twin, COMPAT(githubCheckDetailsRpc)).
    public private(set) var supportsGithubCheckDetails = false

    private let client: any DaemonClient
    private var subscriptionId: String?
    private var lastCompare: CheckoutDiffCompare?
    /// Set by `close()`. A load that was already in flight when the panel closed must not
    /// subscribe afterwards; the store is dropped and recreated on the next open.
    private var isClosed = false

    /// Bumped whenever the host reconnects; the Files page keys its load task on it.
    public var connectionGeneration: Int { files.connectionGeneration }

    internal init(
        workspace: WorkspaceDescriptor, client: any DaemonClient,
        binaryFileReads: BinaryFileReads? = nil, connection: ConnectionGate? = nil
    ) {
        self.workspace = workspace
        self.workspaceId = workspace.id
        self.cwd = workspace.cwd
        self.client = client
        self.files = WorkspaceFiles(
            cwd: workspace.cwd, client: client, binaryFileReads: binaryFileReads,
            connection: connection)
    }

    // MARK: Read state

    public var branch: String? { status?.currentBranch ?? workspace.gitRuntime?.currentBranch }
    public var isDirty: Bool { status?.isDirty ?? workspace.gitRuntime?.isDirty ?? false }
    public var aheadBehind: CheckoutAheadBehind? { status?.aheadBehind ?? workspace.gitRuntime?.aheadBehind }
    public var isGit: Bool { status?.isGit ?? (workspace.projectKind == .git) }
    public var isPaseoOwnedWorktree: Bool { status?.isPaseoOwnedWorktree ?? (workspace.workspaceKind == .worktree) }

    /// Diff stat from the live diff when loaded, else the directory row's summary.
    public var diffStat: WorkspaceDiffStat? {
        guard let diff else { return workspace.diffStat }
        return WorkspaceDiffStat(additions: diff.additions, deletions: diff.deletions)
    }

    public var filesChanged: Int { diff?.files.count ?? 0 }

    /// The comparison for the "changes vs base" view: `all` when the daemon supports it, else
    /// `base` against the workspace base ref. Nil when the status carries no base.
    public var baseCompare: CheckoutDiffCompare? {
        guard let base = status?.baseRefExact ?? status?.baseRef, !base.isEmpty else { return nil }
        return CheckoutDiffCompare(mode: supportsDiffAll ? .all : .base, baseRef: base)
    }

    /// The working-tree comparison, which is what the changes view opens with.
    public var workingCompare: CheckoutDiffCompare { CheckoutDiffCompare(mode: .uncommitted) }

    // MARK: Loading

    /// Loads status, the PR badge and the working diff.
    public func load() async {
        guard !isClosed else { return }
        phase = .loading
        await loadStatus()
        guard !isClosed else { return }
        guard phase == .ready, isGit else { return }
        if status?.hasRemote == true { await loadPrStatus() }
        await loadDiff(compare: workingCompare)
    }

    /// Re-reads the git status snapshot.
    public func loadStatus() async {
        do {
            let status = try await client.send(CheckoutStatusRequest(cwd: cwd))
            self.status = status
            statusError = status.error?.message
            phase = .ready
        } catch {
            statusError = paseoStoreErrorText(error)
            phase = .failed(paseoStoreErrorText(error))
        }
    }

    /// Re-reads the PR badge for the current branch.
    public func loadPrStatus() async {
        do {
            let payload = try await client.send(CheckoutPrStatusRequest(cwd: cwd))
            prStatus = payload.status
            prAuthState = payload.forgeAuthState
            prForge = payload.forge
            prStatusError = payload.error?.message
        } catch {
            prStatusError = paseoStoreErrorText(error)
        }
    }

    /// Whether this check can be drilled into: the host advertises a check-details RPC that
    /// covers the PR's forge, and the check carries a run id the daemon can resolve.
    ///
    /// Upstream requires `repoOwner` and `repoName` before fetching
    /// (`pull-request-panel/pane.tsx`, `handleAddCheckLogsToChat`), so a PR without them falls
    /// back to opening the check's web page.
    public func canLoadCheckDetails(for check: CheckoutPrCheck, in status: CheckoutPrStatus) -> Bool {
        guard supportsCheckDetails(for: status) else { return false }
        guard check.checkRunId != nil || check.workflowRunId != nil else { return false }
        guard let owner = status.repoOwner, !owner.isEmpty,
            let name = status.repoName, !name.isEmpty
        else { return false }
        return true
    }

    /// Fetches one check's output, annotations, failed job log tails and (on GitLab) pipeline.
    ///
    /// Prefers the forge-neutral RPC. The legacy GitHub twin is only used for GitHub when the
    /// host predates `features.forgeCheckDetails` (COMPAT(githubCheckDetailsRpc), remove after
    /// 2027-01-17). A daemon that rejects the request answers `success: false`; that message is
    /// surfaced rather than swallowed.
    public func loadCheckDetails(
        for check: CheckoutPrCheck, in status: CheckoutPrStatus
    ) async throws -> CheckoutCheckDetails {
        guard supportsCheckDetails(for: status) else { throw CheckDetailsError.unsupported }
        guard check.checkRunId != nil || check.workflowRunId != nil,
            let repoOwner = status.repoOwner, !repoOwner.isEmpty,
            let repoName = status.repoName, !repoName.isEmpty
        else { throw CheckDetailsError.notAddressable }
        let checkRunId = check.checkRunId
        let workflowRunId = check.workflowRunId
        let changeRequestNumber = status.number

        // The daemon may fetch up to five job logs for one check; upstream gives this RPC 60s.
        let timeout = Duration.seconds(60)
        let response: CheckoutCheckDetailsResponse
        if supportsForgeCheckDetails {
            response = try await client.send(
                CheckoutForgeGetCheckDetailsRequest(
                    cwd: cwd, repoOwner: repoOwner, repoName: repoName,
                    checkRunId: checkRunId, workflowRunId: workflowRunId,
                    changeRequestNumber: changeRequestNumber),
                timeout: timeout)
        } else {
            response = try await client.send(
                CheckoutGithubGetCheckDetailsRequest(
                    cwd: cwd, repoOwner: repoOwner, repoName: repoName,
                    checkRunId: checkRunId, workflowRunId: workflowRunId,
                    changeRequestNumber: changeRequestNumber),
                timeout: timeout)
        }
        guard response.success else {
            throw CheckDetailsError.failed(
                response.error?.message ?? "The host could not load this check.")
        }
        guard let details = response.details else {
            throw CheckDetailsError.failed("The host returned no check details.")
        }
        return details
    }

    private func supportsCheckDetails(for status: CheckoutPrStatus) -> Bool {
        if supportsForgeCheckDetails { return true }
        let forge = (status.forge ?? "github")
            .trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return forge == "github" && supportsGithubCheckDetails
    }

    /// Subscribes to the legacy JSON diff stream for `compare` (default: the working tree).
    /// Replaces any previous subscription.
    public func loadDiff(compare: CheckoutDiffCompare? = nil) async {
        guard !isClosed else { return }
        guard isGit else {
            diff = nil
            diffPhase = .ready
            return
        }
        let compare = compare ?? workingCompare
        if compare.mode == .all, !supportsDiffAll {
            actionError = "This daemon cannot diff against the merge base."
            return
        }
        await releaseDiff()
        guard !isClosed else { return }
        lastCompare = compare
        diffPhase = .loading
        do {
            let response = try await client.send(
                SubscribeCheckoutDiffRequest(cwd: cwd, compare: compare))
            guard !isClosed else { return }
            subscriptionId = response.subscriptionId
            apply(response)
        } catch {
            diffError = paseoStoreErrorText(error)
            diffPhase = .failed(paseoStoreErrorText(error))
        }
    }

    /// Releases the diff subscription. Called by `HostSession.closeCheckout`.
    public func close() async {
        isClosed = true
        await releaseDiff()
        lastCompare = nil
        files.clearFile()
    }

    // MARK: Mutations

    /// Commits. `addAll` stages every change first (the default the changes view uses).
    public func commit(message: String, addAll: Bool = true) async -> Bool {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            actionError = "A commit message is required."
            return false
        }
        isCommitting = true
        defer { isCommitting = false }
        do {
            let response = try await client.send(
                CheckoutCommitRequest(cwd: cwd, message: trimmed, addAll: addAll))
            guard response.success else {
                actionError = response.error?.message ?? "The commit failed."
                return false
            }
            actionError = nil
            await refresh()
            return true
        } catch {
            actionError = paseoStoreErrorText(error)
            return false
        }
    }

    /// Pushes the current branch to its upstream.
    public func push() async -> Bool {
        isPushing = true
        defer { isPushing = false }
        do {
            let response = try await client.send(CheckoutPushRequest(cwd: cwd))
            guard response.success else {
                actionError = response.error?.message ?? "The push failed."
                return false
            }
            actionError = nil
            await refresh()
            return true
        } catch {
            actionError = paseoStoreErrorText(error)
            return false
        }
    }

    /// Pokes the daemon's git/forge snapshot (when supported) and re-reads status and the diff.
    public func refresh() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        defer { isRefreshing = false }
        if supportsRefresh {
            _ = try? await client.send(CheckoutRefreshRequest(cwd: cwd))
        }
        await loadStatus()
        if diffPhase != .idle {
            await loadDiff(compare: lastCompare)
        }
    }

    // MARK: HostSession handoff

    internal func update(serverInfo: ServerInfo?) {
        supportsDiffAll = serverInfo?.hasFeature("checkoutDiffAll") ?? false
        supportsOwnedSubscriptions = serverInfo?.hasFeature("ownedSubscriptions") ?? false
        supportsRefresh = serverInfo?.hasFeature("checkoutRefresh") ?? false
        supportsForgeCheckDetails = serverInfo?.hasFeature("forgeCheckDetails") ?? false
        supportsGithubCheckDetails = serverInfo?.hasFeature("githubCheckDetails") ?? false
        files.update(
            supportsEntryOps: serverInfo?.hasFeature("fsEntryOps") ?? false,
            supportsEntryDuplicate: serverInfo?.hasFeature("fsEntryDuplicate") ?? false,
            supportsFileEditing: serverInfo?.hasFeature("workspaceFileEditing") ?? false)
    }

    /// Called on every `session.checkout(for:)` (chat, composer, panel): a descriptor equal to the one
    /// held must not notify the readers of `workspace`.
    internal func update(workspace: WorkspaceDescriptor) {
        if self.workspace != workspace { self.workspace = workspace }
    }

    /// A pushed `checkout_status_update`.
    internal func handle(_ update: CheckoutStatusUpdate) {
        guard update.status.cwd == cwd else { return }
        // Pushes repeat what is held while git settles; write only what changed.
        if status != update.status { status = update.status }
        let message = update.status.error?.message
        if statusError != message { statusError = message }
        if let payload = update.prStatus {
            if prStatus != payload.status { prStatus = payload.status }
            if prAuthState != payload.forgeAuthState { prAuthState = payload.forgeAuthState }
            if prForge != payload.forge { prForge = payload.forge }
            let prMessage = payload.error?.message
            if prStatusError != prMessage { prStatusError = prMessage }
        }
        if phase != .ready { phase = .ready }
    }

    /// A pushed `checkout_diff_update`.
    internal func handle(_ update: CheckoutDiff) {
        guard update.cwd == cwd else { return }
        if let expected = subscriptionId, let actual = update.subscriptionId, expected != actual {
            return
        }
        if subscriptionId == nil { subscriptionId = update.subscriptionId }
        apply(update)
    }

    /// After a reconnect the daemon forgot the subscription: reload and re-subscribe. The open
    /// Files page and viewer reload here too, since the daemon may have moved on while away.
    internal func resubscribe() async {
        subscriptionId = nil
        await loadStatus()
        await files.resyncIfNeeded()
        guard phase == .ready, isGit else { return }
        if let lastCompare { await loadDiff(compare: lastCompare) }
    }

    // MARK: Internals

    private func apply(_ diff: CheckoutDiff) {
        if self.diff != diff { self.diff = diff }
        if let error = diff.error {
            if diffError != error.message { diffError = error.message }
            if diffPhase != .failed(error.message) { diffPhase = .failed(error.message) }
        } else {
            if diffError != nil { diffError = nil }
            if diffPhase != .ready { diffPhase = .ready }
        }
    }

    private func releaseDiff() async {
        guard let subscriptionId else { return }
        self.subscriptionId = nil
        if supportsOwnedSubscriptions {
            _ = try? await client.send(SubscriptionReleaseRequest(subscriptionId: subscriptionId))
        } else {
            await client.sendFireAndForget(UnsubscribeCheckoutDiffRequest(subscriptionId: subscriptionId))
        }
    }
}

private extension DaemonClient {
    /// Sends an RPC whose protocol has no correlated response. The frame goes out; the pending
    /// waiter is dropped when the short timeout expires. Failures are ignored — a dead socket
    /// reconnects on its own.
    func sendFireAndForget<R: PaseoRequest>(_ request: R) async {
        _ = try? await send(request, timeout: .milliseconds(250))
    }
}
