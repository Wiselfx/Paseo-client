import Foundation
import Observation
import PaseoKit
import PaseoProtocol

// Workspace recovery, after upstream `packages/app/src/workspace-recovery/model.ts` and
// `use-workspace-recovery.ts`.
//
// A workspace can vanish from the directory because it was archived. Inspecting tells us whether
// the host can bring it back: `unarchive` when the directory still exists, `restore` when the
// worktree was deleted and must be recreated from its kept branch. Restoring is explicit and only
// restores the workspace record; its agents stay archived until the user unarchives each one
// (upstream `#4736`), so this file never unarchives agents.

/// The three phases of a supported recovery, after `resolveRecoveryPhase`.
public enum WorkspaceRecoveryPhase: Sendable, Equatable {
    case ready
    case restoring
    case failed
}

/// What the sheet can show for one workspace. Mirrors `WorkspaceRecoveryModel` upstream.
public enum WorkspaceRecoveryModel: Sendable, Equatable {
    case idle
    case checking
    case needsHostUpgrade
    case recoverable(WorkspaceRecoveryState.Recoverable, phase: WorkspaceRecoveryPhase, error: String?)
    /// A newer host offered an action this client does not know how to run.
    case unsupportedAction(action: String)
    case unavailable(WorkspaceRecoveryState.Unavailable)
    case inspectionFailed(error: String)
}

/// Inputs for the inspection half of the model.
public struct WorkspaceRecoveryInspection: Sendable, Equatable {
    public var isPending: Bool
    public var error: String?
    public var state: WorkspaceRecoveryState?

    public init(isPending: Bool, error: String?, state: WorkspaceRecoveryState?) {
        self.isPending = isPending
        self.error = error
        self.state = state
    }
}

/// Inputs for the restore half of the model.
public struct WorkspaceRecoveryRestoreProgress: Sendable, Equatable {
    public var isPending: Bool
    public var error: String?

    public init(isPending: Bool, error: String?) {
        self.isPending = isPending
        self.error = error
    }
}

/// Pure resolver, kept free of the store so the transitions can be tested without a socket.
/// The order of the checks matters: a restore in flight stays visible even if the connection
/// drops, exactly like upstream.
public func resolveWorkspaceRecoveryModel(
    enabled: Bool,
    connected: Bool,
    hasClient: Bool,
    hasServerInfo: Bool,
    supportsRecovery: Bool,
    inspection: WorkspaceRecoveryInspection,
    restore: WorkspaceRecoveryRestoreProgress
) -> WorkspaceRecoveryModel {
    let supported = supportedRecovery(inspection.state)
    if restore.isPending, let supported {
        return .recoverable(supported, phase: .restoring, error: nil)
    }
    if !enabled || !connected || !hasClient {
        return .idle
    }
    if !hasServerInfo {
        return .checking
    }
    if !supportsRecovery {
        return .needsHostUpgrade
    }
    if inspection.isPending {
        return .checking
    }
    if let error = inspection.error {
        return .inspectionFailed(error: error)
    }
    switch inspection.state {
    case .unavailable(let unavailable):
        return .unavailable(unavailable)
    case .recoverable(let recovery):
        guard isSupportedRecoveryAction(recovery.action) else {
            return .unsupportedAction(action: recovery.action)
        }
        return .recoverable(
            recovery,
            phase: recoveryPhase(pending: restore.isPending, error: restore.error),
            error: restore.error)
    case nil:
        return .checking
    }
}

private func supportedRecovery(
    _ state: WorkspaceRecoveryState?
) -> WorkspaceRecoveryState.Recoverable? {
    guard case .recoverable(let recovery) = state,
        isSupportedRecoveryAction(recovery.action)
    else { return nil }
    return recovery
}

private func isSupportedRecoveryAction(_ action: String) -> Bool {
    action == "restore" || action == "unarchive"
}

private func recoveryPhase(pending: Bool, error: String?) -> WorkspaceRecoveryPhase {
    if pending { return .restoring }
    if error != nil { return .failed }
    return .ready
}

/// Inspects one workspace and, when it is recoverable, restores or unarchives it.
///
/// Created by the recovery sheet after a workspace link names a workspace the hydrated directory
/// no longer lists. The store sends only when the host advertises `features.workspaceRecovery`;
/// an older host resolves to `needsHostUpgrade` and no request is made.
@MainActor @Observable
public final class WorkspaceRecoveryStore {
    public private(set) var inspection: WorkspaceRecoveryState?
    public private(set) var isInspecting = false
    public private(set) var inspectionError: String?
    public private(set) var isRestoring = false
    public private(set) var restoreError: String?

    private let session: HostSession
    private let workspaceId: String

    public init(session: HostSession, workspaceId: String) {
        self.session = session
        self.workspaceId = workspaceId
    }

    /// True once the host has put the workspace back in the directory (the sheet closes on it).
    public var isRecovered: Bool {
        session.workspaceDirectory.workspace(id: workspaceId) != nil
    }

    public var state: WorkspaceRecoveryModel {
        var connected = false
        if case .connected = session.connection { connected = true }
        return resolveWorkspaceRecoveryModel(
            enabled: true,
            connected: connected,
            hasClient: true,
            hasServerInfo: session.serverInfo != nil,
            supportsRecovery: session.workspaceDirectory.supportsWorkspaceRecovery,
            inspection: WorkspaceRecoveryInspection(
                isPending: isInspecting, error: inspectionError, state: inspection),
            restore: WorkspaceRecoveryRestoreProgress(
                isPending: isRestoring, error: restoreError))
    }

    /// Whether the inspection can be sent: connected, with the host's feature list and the
    /// recovery capability known.
    public var canInspect: Bool {
        guard case .connected = session.connection else { return false }
        return session.serverInfo != nil && session.workspaceDirectory.supportsWorkspaceRecovery
    }

    /// One inspection per presentation. Also used when the sheet was opened while the host was
    /// still answering `server_info`: the sheet calls it again once `canInspect` turns true.
    public func inspectIfNeeded() async {
        guard !isRecovered, inspection == nil, inspectionError == nil, !isInspecting else { return }
        await inspect()
    }

    public func retryInspection() async {
        guard !isRecovered else { return }
        await inspect()
    }

    /// Restores or unarchives the workspace. The button label and working state come from
    /// `state`; on a rejected restore the phase becomes `.failed` with the host's message.
    public func restore() async {
        guard case .recoverable(let recovery, let phase, _) = state,
            phase != .restoring,
            isSupportedRecoveryAction(recovery.action)
        else { return }

        isRestoring = true
        restoreError = nil
        defer { isRestoring = false }

        // Let the restoring state paint before a fast host answers. Upstream waits two frames
        // and at least 350 ms so the workspace does not appear to pop in under the gate.
        await Task.yield()
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(350))

        do {
            // No client-side deadline: the host may queue the restore behind an archive/removal
            // and then run a bounded worktree stage. Upstream waits for the terminal response or
            // a transport disconnect rather than timing out mid-workflow (`timeout: 0`).
            let response = try await session.daemonClient.sendWithoutTimeout(
                WorkspaceRecoveryRestoreRequest(workspaceId: workspaceId))
            guard response.accepted else {
                restoreError = response.error ?? "The host rejected the workspace recovery."
                return
            }
            if !isRecovered {
                // The host publishes `workspace_update` before it answers, but the directory
                // applies the push on its own task. Give it a moment, then fall back to a reload
                // only when no load is already in flight (`reload()` is a no-op then). The sheet
                // closes on `isRecovered`; a slow push must not flash a false failure here.
                try? await Task.sleep(for: .milliseconds(150))
            }
            if !isRecovered, !session.workspaceDirectory.isLoading {
                await session.workspaceDirectory.reload()
            }
        } catch {
            restoreError = paseoStoreErrorText(error)
        }
    }

    private func inspect() async {
        guard canInspect, !isInspecting else { return }
        isInspecting = true
        inspectionError = nil
        defer { isInspecting = false }
        do {
            let response = try await session.daemonClient.send(
                WorkspaceRecoveryInspectRequest(workspaceId: workspaceId))
            inspection = response.state
        } catch {
            inspectionError = paseoStoreErrorText(error)
        }
    }
}
