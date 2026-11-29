import Foundation
import PaseoProtocol
import Testing

@testable import PaseoStore

/// GT34: the pure recovery state machine, after
/// `workspace-recovery/model.ts` and its `model.test.ts` (including newer-action tolerance).
@Suite struct WorkspaceRecoveryModelTests {
    private func recoverable(_ action: String = "restore", branch: String? = "feature") -> WorkspaceRecoveryState {
        .recoverable(
            .init(
                workspaceId: "wks_1", workspaceName: "Feature branch", action: action,
                branch: branch))
    }

    private func resolve(
        enabled: Bool = true,
        connected: Bool = true,
        hasClient: Bool = true,
        hasServerInfo: Bool = true,
        supportsRecovery: Bool = true,
        state: WorkspaceRecoveryState? = nil,
        inspecting: Bool = false,
        inspectionError: String? = nil,
        restoring: Bool = false,
        restoreError: String? = nil
    ) -> WorkspaceRecoveryModel {
        resolveWorkspaceRecoveryModel(
            enabled: enabled,
            connected: connected,
            hasClient: hasClient,
            hasServerInfo: hasServerInfo,
            supportsRecovery: supportsRecovery,
            inspection: .init(isPending: inspecting, error: inspectionError, state: state),
            restore: .init(isPending: restoring, error: restoreError))
    }

    @Test func notConnectedResolvesIdle() {
        #expect(resolve(connected: false) == .idle)
    }

    @Test func disabledResolvesIdle() {
        #expect(resolve(enabled: false) == .idle)
    }

    @Test func missingServerInfoChecks() {
        #expect(resolve(hasServerInfo: false) == .checking)
    }

    @Test func olderHostNeedsUpgrade() {
        #expect(resolve(supportsRecovery: false) == .needsHostUpgrade)
    }

    @Test func pendingInspectionChecks() {
        #expect(resolve(inspecting: true) == .checking)
    }

    @Test func failedInspectionSurfacesTheError() {
        #expect(resolve(inspectionError: "The host is unreachable.") == .inspectionFailed(error: "The host is unreachable."))
    }

    @Test func unavailableIsShownWithTheHostMessage() {
        let unavailable = WorkspaceRecoveryState.unavailable(
            .init(
                workspaceId: "wks_1", reason: "workspace_directory_missing",
                message: "The archived workspace directory no longer exists."))
        #expect(resolve(state: unavailable) == .unavailable(unavailable))
    }

    @Test func recoverableReadyOffersTheHostAction() throws {
        let model = resolve(state: recoverable())
        guard case .recoverable(let recovery, let phase, let error) = model else {
            Issue.record("expected a recoverable model")
            return
        }
        #expect(recovery.action == "restore")
        #expect(recovery.branch == "feature")
        #expect(phase == .ready)
        #expect(error == nil)
    }

    @Test func unarchiveIsSupported() throws {
        let model = resolve(state: recoverable("unarchive"))
        guard case .recoverable(let recovery, _, _) = model else {
            Issue.record("expected a recoverable model")
            return
        }
        #expect(recovery.action == "unarchive")
    }

    @Test func newerActionStaysVisibleButNonActionable() {
        #expect(
            resolve(state: recoverable("repair_from_snapshot"))
                == .unsupportedAction(action: "repair_from_snapshot"))
    }

    @Test func restoringWinsEvenWhenTheConnectionDrops() {
        let model = resolve(state: recoverable(), connected: false, restoring: true)
        guard case .recoverable(_, let phase, let error) = model else {
            Issue.record("expected a recoverable model")
            return
        }
        #expect(phase == .restoring)
        #expect(error == nil)
    }

    @Test func rejectedRestoreBecomesFailedWithTheError() {
        let model = resolve(state: recoverable(), restoreError: "Project root is missing.")
        guard case .recoverable(_, let phase, let error) = model else {
            Issue.record("expected a recoverable model")
            return
        }
        #expect(phase == .failed)
        #expect(error == "Project root is missing.")
    }
}
