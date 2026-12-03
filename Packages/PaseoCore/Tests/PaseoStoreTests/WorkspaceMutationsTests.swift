import Foundation
import PaseoKit
import PaseoProtocol
import PaseoFixtures
import Testing

@testable import PaseoStore

/// M2.8: project rename, workspace pin/unpin, base branch, and archive undo.
@Suite @MainActor
struct WorkspaceMutationsTests {
    private func makeDirectory(features: Bool = true) throws -> (WorkspaceDirectory, FakeDaemonClient) {
        let client = FakeDaemonClient()
        let directory = WorkspaceDirectory(client: client)
        if features { directory.update(serverInfo: try Load.workspaceServerInfo()) }
        return (directory, client)
    }

    /// A server_info with exactly the features named (full session envelope).
    private func serverInfo(features: [String: Bool]) throws -> ServerInfo {
        let object: [String: Any] = [
            "type": "session",
            "message": [
                "type": "status",
                "payload": [
                    "status": "server_info",
                    "protocolVersion": 1,
                    "serverId": "srv_FIXTURE",
                    "hostname": "fixture-host",
                    "version": "0.0.1",
                    "features": features,
                ],
            ],
        ]
        let data = try JSONSerialization.data(withJSONObject: object)
        return try Load.decoder.decode(SessionPayloadEnvelope<ServerInfo>.self, from: data).payload
    }

    // MARK: Project rename

    @Test func renameProjectStoresAndClearsTheOverride() async throws {
        let (directory, client) = try makeDirectory()
        client.on(ProjectListRequest.self) { _ in try Load.projectList() }
        client.on(FetchWorkspacesRequest.self) { _ in try Load.workspaceDirectory() }
        await directory.start()
        let project = try #require(try Load.projectList().projects.first)

        client.on(ProjectRenameRequest.self) { request in
            ProjectRenameRequest.Response(
                requestId: request.requestId,
                projectId: request.projectId,
                accepted: true,
                customName: request.customName,
                error: nil)
        }

        let renamed = await directory.renameProject(project.projectId, to: "  Custom name  ")
        #expect(renamed)
        #expect(directory.project(id: project.projectId)?.projectCustomName == "Custom name")
        let sent = try #require(client.requests(ProjectRenameRequest.self).first)
        #expect(sent.customName == "Custom name")

        // Whitespace-only clears, and the daemon answers null — the row reverts locally.
        let cleared = await directory.renameProject(project.projectId, to: "   ")
        #expect(cleared)
        #expect(directory.project(id: project.projectId)?.projectCustomName == nil)
        let clearRequest = try #require(client.requests(ProjectRenameRequest.self).last)
        #expect(clearRequest.customName == nil)
    }

    @Test func renameProjectFailureKeepsTheRowAndSurfacesTheError() async throws {
        let (directory, client) = try makeDirectory()
        client.on(ProjectListRequest.self) { _ in try Load.projectList() }
        client.on(FetchWorkspacesRequest.self) { _ in try Load.workspaceDirectory() }
        await directory.start()
        let project = try #require(try Load.projectList().projects.first)
        let original = project.projectCustomName

        client.on(ProjectRenameRequest.self) { request in
            ProjectRenameRequest.Response(
                requestId: request.requestId,
                projectId: request.projectId,
                accepted: false,
                customName: nil,
                error: "duplicate name")
        }

        let ok = await directory.renameProject(project.projectId, to: "Custom")
        #expect(!ok)
        #expect(directory.actionError == "duplicate name")
        #expect(directory.project(id: project.projectId)?.projectCustomName == original)
    }

    @Test func renameProjectIgnoresUnknownRoutes() async throws {
        let (directory, client) = try makeDirectory()
        let project = try #require(try Load.projectList().projects.first)

        client.on(ProjectRenameRequest.self) { _ in
            throw FakeDaemonClient.FakeError.noHandler("project.rename.request")
        }
        let ok = await directory.renameProject(project.projectId, to: "Custom")
        #expect(!ok)
        #expect(directory.actionError != nil)
    }

    // MARK: Pin / Unpin

    @Test func setPinnedPinsAndUnpinsOptimistically() async throws {
        let (directory, client) = try makeDirectory()
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))
        #expect(workspace.isPinned == false)

        client.on(WorkspacePinSetRequest.self) { request in
            WorkspacePinSetRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: true,
                pinnedAt: request.pinned ? "2026-11-09T07:19:05.954Z" : nil,
                error: nil)
        }

        let pinned = await directory.setPinned(workspace.id, true)
        #expect(pinned)
        #expect(directory.workspace(id: workspace.id)?.isPinned == true)
        #expect(directory.workspace(id: workspace.id)?.pinnedAt != nil)

        let unpinned = await directory.setPinned(workspace.id, false)
        #expect(unpinned)
        #expect(directory.workspace(id: workspace.id)?.isPinned == false)
        #expect(directory.workspace(id: workspace.id)?.pinnedAt == nil)

        let requests = client.requests(WorkspacePinSetRequest.self)
        #expect(requests.map(\.pinned) == [true, false])
    }

    @Test func setPinnedRollsBackWhenTheDaemonRejects() async throws {
        let (directory, client) = try makeDirectory()
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        client.on(WorkspacePinSetRequest.self) { request in
            WorkspacePinSetRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: false,
                pinnedAt: nil,
                error: "not a worktree")
        }

        let ok = await directory.setPinned(workspace.id, true)
        #expect(!ok)
        // Rolled back: the row shows its previous state and the error is set.
        #expect(directory.workspace(id: workspace.id)?.isPinned == false)
        #expect(directory.workspace(id: workspace.id)?.pinnedAt == nil)
        #expect(directory.actionError == "not a worktree")
    }

    @Test func setPinnedRollsBackOnSocketFailure() async throws {
        let (directory, client) = try makeDirectory()
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        client.on(WorkspacePinSetRequest.self) { _ in
            throw FakeDaemonClient.FakeError.noHandler("workspace.pin.set.request")
        }

        let ok = await directory.setPinned(workspace.id, true)
        #expect(!ok)
        #expect(directory.workspace(id: workspace.id)?.isPinned == false)
        #expect(directory.actionError != nil)
    }

    @Test func setPinnedIsGatedOnTheFeature() async throws {
        let (directory, client) = try makeDirectory(features: false)
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        let ok = await directory.setPinned(workspace.id, true)
        #expect(!ok)
        #expect(directory.actionError != nil)
        #expect(client.requests(WorkspacePinSetRequest.self).isEmpty)
    }

    @Test func setPinnedIsGatedPerFeatureNotGlobally() async throws {
        // Base branch present, pinning absent: base branch gates open while pin gates shut.
        let client = FakeDaemonClient()
        let directory = WorkspaceDirectory(client: client)
        directory.update(serverInfo: try serverInfo(features: [
            "workspaceBaseBranch": true,
        ]))
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        client.on(WorkspaceBaseBranchSetRequest.self) { request in
            WorkspaceBaseBranchSetRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: true,
                baseRef: request.baseRef,
                error: nil)
        }

        let ok = await directory.setBaseBranch(workspace.id, baseRef: "refs/heads/main")
        #expect(ok)
        #expect(client.requests(WorkspaceBaseBranchSetRequest.self).count == 1)

        let pinned = await directory.setPinned(workspace.id, true)
        #expect(!pinned)
        #expect(client.requests(WorkspacePinSetRequest.self).isEmpty)
    }

    // MARK: Base branch

    @Test func setBaseBranchSendsAndSurfacesErrors() async throws {
        let (directory, client) = try makeDirectory()
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        client.on(WorkspaceBaseBranchSetRequest.self) { request in
            WorkspaceBaseBranchSetRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: true,
                baseRef: request.baseRef,
                error: nil)
        }

        let ok = await directory.setBaseBranch(workspace.id, baseRef: "refs/heads/main")
        #expect(ok)
        #expect(client.requests(WorkspaceBaseBranchSetRequest.self).first?.baseRef == "refs/heads/main")

        client.on(WorkspaceBaseBranchSetRequest.self) { request in
            WorkspaceBaseBranchSetRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: false,
                baseRef: nil,
                error: "Workspace is not a Paseo worktree")
        }
        let rejected = await directory.setBaseBranch(workspace.id, baseRef: "refs/heads/main")
        #expect(!rejected)
        #expect(directory.actionError == "Workspace is not a Paseo worktree")

        let blank = await directory.setBaseBranch(workspace.id, baseRef: "  ")
        #expect(!blank)
        #expect(client.requests(WorkspaceBaseBranchSetRequest.self).count == 2)
    }

    @Test func setBaseBranchIsGatedOnTheFeature() async throws {
        let client = FakeDaemonClient()
        let directory = WorkspaceDirectory(client: client)
        directory.update(serverInfo: try serverInfo(features: [:]))

        let ok = await directory.setBaseBranch("wks_fixture", baseRef: "refs/heads/main")
        #expect(!ok)
        #expect(directory.actionError != nil)
        #expect(client.requests(WorkspaceBaseBranchSetRequest.self).isEmpty)
    }

    // MARK: Archive with undo

    @Test func archiveWithUndoHidesTheRowAndUndoRestoresIt() async throws {
        let (directory, client) = try makeDirectory()
        // The captured sandbox server_info predates archive undo; add it explicitly.
        directory.update(serverInfo: try serverInfo(features: [
            "workspaceList": true,
            "workspaceArchiveUndo": true,
        ]))
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        client.on(ArchiveWorkspaceRequest.self) { request in
            ArchiveWorkspaceRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                archivedAt: "2026-11-09T07:00:00.000Z",
                error: nil,
                canceled: nil)
        }
        let archived = await directory.archiveWorkspaceWithUndo(workspace.id)
        #expect(archived)
        #expect(directory.workspace(id: workspace.id) == nil)
        #expect(directory.actionError == nil)

        // No push is simulated here; the local snapshot re-inserts the row.
        client.on(WorkspaceArchiveUndoRequest.self) { request in
            WorkspaceArchiveUndoRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: true,
                error: nil)
        }
        let undone = await directory.undoArchive(workspace.id)
        #expect(undone)
        #expect(directory.workspace(id: workspace.id) != nil)
        #expect(directory.actionError == nil)
    }

    /// c9ec9863ba: `force` is additive and every other archive path must look unchanged.
    @Test func archiveWithUndoSendsForceOnlyWhenRequested() async throws {
        let (directory, client) = try makeDirectory()
        directory.update(serverInfo: try serverInfo(features: [
            "workspaceArchiveUndo": true,
        ]))
        let clean = try Load.sandboxWorkspace()
        var dirty = clean
        dirty.id = "wks_dirty"
        directory.apply(.upsert(clean, seq: nil))
        directory.apply(.upsert(dirty, seq: nil))

        client.on(ArchiveWorkspaceRequest.self) { request in
            ArchiveWorkspaceRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                archivedAt: "2026-11-09T07:00:00.000Z",
                error: nil,
                canceled: nil)
        }
        _ = await directory.archiveWorkspaceWithUndo(clean.id)
        _ = await directory.archiveWorkspaceWithUndo(dirty.id, force: true)

        let requests = client.requests(ArchiveWorkspaceRequest.self)
        #expect(requests.first { $0.workspaceId == clean.id }?.force == nil)
        #expect(requests.first { $0.workspaceId == dirty.id }?.force == true)
    }

    @Test func plainArchiveSendsForceToo() async throws {
        let (directory, client) = try makeDirectory(features: false)
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))
        client.on(ArchiveWorkspaceRequest.self) { request in
            ArchiveWorkspaceRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                archivedAt: "2026-11-09T07:00:00.000Z",
                error: nil,
                canceled: nil)
        }

        let archived = await directory.archiveWorkspace(workspace.id, force: true)
        #expect(archived)
        #expect(client.requests(ArchiveWorkspaceRequest.self).first?.force == true)
    }

    @Test func canceledArchiveKeepsTheRow() async throws {
        let (directory, client) = try makeDirectory()
        directory.update(serverInfo: try serverInfo(features: [
            "workspaceArchiveUndo": true,
        ]))
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        client.on(ArchiveWorkspaceRequest.self) { request in
            ArchiveWorkspaceRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                archivedAt: nil,
                error: "an undo won",
                canceled: true)
        }
        let archived = await directory.archiveWorkspaceWithUndo(workspace.id)
        #expect(!archived)
        #expect(directory.workspace(id: workspace.id) != nil)
        #expect(directory.actionError == "an undo won")
    }

    @Test func failedArchiveRestoresTheRow() async throws {
        let (directory, client) = try makeDirectory()
        directory.update(serverInfo: try serverInfo(features: [
            "workspaceArchiveUndo": true,
        ]))
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        client.on(ArchiveWorkspaceRequest.self) { _ in
            throw FakeDaemonClient.FakeError.noHandler("archive_workspace_request")
        }
        let archived = await directory.archiveWorkspaceWithUndo(workspace.id)
        #expect(!archived)
        #expect(directory.workspace(id: workspace.id) != nil)
        #expect(directory.actionError != nil)
    }

    @Test func archiveUndoFallsBackToPlainArchiveWhenUngated() async throws {
        let (directory, client) = try makeDirectory(features: false)
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        client.on(ArchiveWorkspaceRequest.self) { request in
            ArchiveWorkspaceRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                archivedAt: "2026-11-09T07:00:00.000Z",
                error: nil,
                canceled: nil)
        }
        let archived = await directory.archiveWorkspaceWithUndo(workspace.id)
        #expect(archived)
        #expect(directory.workspace(id: workspace.id) == nil)

        let undo = await directory.undoArchive(workspace.id)
        #expect(!undo)
        #expect(directory.actionError != nil)
        #expect(client.requests(WorkspaceArchiveUndoRequest.self).isEmpty)
    }

    @Test func undoArchiveFailureSurfacesTheErrorAndKeepsTheSnapshot() async throws {
        let (directory, client) = try makeDirectory()
        directory.update(serverInfo: try serverInfo(features: [
            "workspaceArchiveUndo": true,
        ]))
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        client.on(ArchiveWorkspaceRequest.self) { request in
            ArchiveWorkspaceRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                archivedAt: "2026-11-09T07:00:00.000Z",
                error: nil,
                canceled: nil)
        }
        _ = await directory.archiveWorkspaceWithUndo(workspace.id)

        client.on(WorkspaceArchiveUndoRequest.self) { request in
            WorkspaceArchiveUndoRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: false,
                error: "already restored")
        }
        let undone = await directory.undoArchive(workspace.id)
        #expect(!undone)
        #expect(directory.actionError == "already restored")

        // A later undo attempt can still succeed (the snapshot is kept while the row is gone).
        client.on(WorkspaceArchiveUndoRequest.self) { request in
            WorkspaceArchiveUndoRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: true,
                error: nil)
        }
        let retried = await directory.undoArchive(workspace.id)
        #expect(retried)
        #expect(directory.workspace(id: workspace.id) != nil)
    }

    // MARK: Archive a batch with undo (SA15)

    @Test func archiveBatchHidesEveryRowAndOneUndoRestoresThem() async throws {
        let (directory, client) = try makeDirectory()
        directory.update(serverInfo: try serverInfo(features: [
            "workspaceArchiveUndo": true,
        ]))
        let first = try Load.sandboxWorkspace()
        var second = first
        second.id = "wks_second"
        second.name = "second"
        directory.apply(.upsert(first, seq: nil))
        directory.apply(.upsert(second, seq: nil))

        client.on(ArchiveWorkspaceRequest.self) { request in
            ArchiveWorkspaceRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                archivedAt: "2026-11-09T07:00:00.000Z",
                error: nil,
                canceled: nil)
        }
        let result = await directory.archiveWorkspacesWithUndo([first.id, second.id])
        #expect(result.allSucceeded)
        #expect(directory.workspace(id: first.id) == nil)
        #expect(directory.workspace(id: second.id) == nil)

        client.on(WorkspaceArchiveUndoRequest.self) { request in
            WorkspaceArchiveUndoRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: true,
                error: nil)
        }
        let failures = await directory.undoArchivedWorkspaces([first.id, second.id])
        #expect(failures.isEmpty)
        #expect(directory.workspace(id: first.id) != nil)
        #expect(directory.workspace(id: second.id) != nil)
    }

    /// Only the dirty worktrees the user confirmed carry `force` (upstream's `dirtyWorktrees`).
    @Test func archiveBatchForcesOnlyTheConfirmedDirtyWorktrees() async throws {
        let (directory, client) = try makeDirectory()
        directory.update(serverInfo: try serverInfo(features: [
            "workspaceArchiveUndo": true,
        ]))
        let first = try Load.sandboxWorkspace()
        var second = first
        second.id = "wks_second"
        second.name = "second"
        directory.apply(.upsert(first, seq: nil))
        directory.apply(.upsert(second, seq: nil))

        client.on(ArchiveWorkspaceRequest.self) { request in
            ArchiveWorkspaceRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                archivedAt: "2026-11-09T07:00:00.000Z",
                error: nil,
                canceled: nil)
        }
        _ = await directory.archiveWorkspacesWithUndo(
            [first.id, second.id], forceIds: [second.id])

        let requests = client.requests(ArchiveWorkspaceRequest.self)
        #expect(requests.first { $0.workspaceId == first.id }?.force == nil)
        #expect(requests.first { $0.workspaceId == second.id }?.force == true)
    }

    @Test func archiveBatchRestoresOnlyTheRowThatFailed() async throws {
        let (directory, client) = try makeDirectory()
        directory.update(serverInfo: try serverInfo(features: [
            "workspaceArchiveUndo": true,
        ]))
        let first = try Load.sandboxWorkspace()
        var second = first
        second.id = "wks_second"
        second.name = "second"
        directory.apply(.upsert(first, seq: nil))
        directory.apply(.upsert(second, seq: nil))

        client.on(ArchiveWorkspaceRequest.self) { request in
            if request.workspaceId == "wks_second" {
                return ArchiveWorkspaceRequest.Response(
                    requestId: request.requestId,
                    workspaceId: request.workspaceId,
                    archivedAt: nil,
                    error: "host refused",
                    canceled: nil)
            }
            return ArchiveWorkspaceRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                archivedAt: "2026-11-09T07:00:00.000Z",
                error: nil,
                canceled: nil)
        }
        let result = await directory.archiveWorkspacesWithUndo([first.id, second.id])
        #expect(result.failures.map(\.workspaceId) == [second.id])
        #expect(result.failures.first?.message == "host refused")
        #expect(directory.workspace(id: first.id) == nil)
        #expect(directory.workspace(id: second.id) != nil)
    }

    @Test func batchUndoFailureKeepsTheSnapshotForRetry() async throws {
        let (directory, client) = try makeDirectory()
        directory.update(serverInfo: try serverInfo(features: [
            "workspaceArchiveUndo": true,
        ]))
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        client.on(ArchiveWorkspaceRequest.self) { request in
            ArchiveWorkspaceRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                archivedAt: "2026-11-09T07:00:00.000Z",
                error: nil,
                canceled: nil)
        }
        let archived = await directory.archiveWorkspacesWithUndo([workspace.id])
        #expect(archived.allSucceeded)

        client.on(WorkspaceArchiveUndoRequest.self) { request in
            WorkspaceArchiveUndoRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: false,
                error: "already restored")
        }
        let failures = await directory.undoArchivedWorkspaces([workspace.id])
        #expect(failures.map(\.workspaceId) == [workspace.id])
        #expect(directory.workspace(id: workspace.id) == nil)

        client.on(WorkspaceArchiveUndoRequest.self) { request in
            WorkspaceArchiveUndoRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: true,
                error: nil)
        }
        let retried = await directory.undoArchivedWorkspaces([workspace.id])
        #expect(retried.isEmpty)
        #expect(directory.workspace(id: workspace.id) != nil)
    }

    @Test func undoClearsTheSnapshotWhenThePushReAddedTheRowFirst() async throws {
        let (directory, client) = try makeDirectory()
        directory.update(serverInfo: try serverInfo(features: [
            "workspaceArchiveUndo": true,
        ]))
        let workspace = try Load.sandboxWorkspace()
        directory.apply(.upsert(workspace, seq: nil))

        client.on(ArchiveWorkspaceRequest.self) { request in
            ArchiveWorkspaceRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                archivedAt: "2026-11-09T07:00:00.000Z",
                error: nil,
                canceled: nil)
        }
        _ = await directory.archiveWorkspaceWithUndo(workspace.id)
        #expect(directory.lastArchiveSnapshot != nil)

        // The daemon's `workspace_update` re-adds the row before the undo returns, so the
        // snapshot is not used — but it must not outlive the undo either.
        directory.apply(.upsert(workspace, seq: nil))
        client.on(WorkspaceArchiveUndoRequest.self) { request in
            WorkspaceArchiveUndoRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: true,
                error: nil)
        }

        let undone = await directory.undoArchive(workspace.id)

        #expect(undone)
        #expect(directory.lastArchiveSnapshot == nil)
    }

    // MARK: Restore an archived workspace

    @Test func restoreArchivedWorkspaceSendsArchiveUndo() async throws {
        let (directory, client) = try makeDirectory()
        directory.update(serverInfo: try serverInfo(features: ["workspaceArchiveUndo": true]))
        let workspace = try Load.sandboxWorkspace()

        client.on(WorkspaceArchiveUndoRequest.self) { request in
            WorkspaceArchiveUndoRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: true,
                error: nil)
        }

        let restored = await directory.restoreArchivedWorkspace(workspace.id)

        #expect(restored)
        #expect(directory.actionError == nil)
        let sent = try #require(client.requests(WorkspaceArchiveUndoRequest.self).first)
        #expect(sent.workspaceId == workspace.id)
    }

    @Test func restoreArchivedWorkspaceIsGatedOnTheFeature() async throws {
        let client = FakeDaemonClient()
        let directory = WorkspaceDirectory(client: client)
        directory.update(serverInfo: try serverInfo(features: [:]))

        let restored = await directory.restoreArchivedWorkspace("wks_fixture")

        #expect(!restored)
        #expect(directory.actionError != nil)
        #expect(client.requests(WorkspaceArchiveUndoRequest.self).isEmpty)
    }

    @Test func restoreArchivedWorkspaceSurfacesTheDaemonError() async throws {
        let (directory, client) = try makeDirectory()
        directory.update(serverInfo: try serverInfo(features: ["workspaceArchiveUndo": true]))

        client.on(WorkspaceArchiveUndoRequest.self) { request in
            WorkspaceArchiveUndoRequest.Response(
                requestId: request.requestId,
                workspaceId: request.workspaceId,
                accepted: false,
                error: "workspace no longer known")
        }

        let restored = await directory.restoreArchivedWorkspace("wks_gone")

        #expect(!restored)
        #expect(directory.actionError == "workspace no longer known")
    }

    // MARK: Fixtures

    @Test func mutationFixturesDecode() throws {
        let pin = try Load.decoder.decode(
            SessionPayloadEnvelope<WorkspacePinSetRequest.Response>.self,
            from: Fixture.data("workspace_pin_set_response", in: "workspaces")
        ).payload
        #expect(pin.accepted)
        #expect(pin.pinnedAt != nil)

        let unpin = try Load.decoder.decode(
            SessionPayloadEnvelope<WorkspacePinSetRequest.Response>.self,
            from: Fixture.data("workspace_pin_set_unpin_response", in: "workspaces")
        ).payload
        #expect(unpin.accepted)
        #expect(unpin.pinnedAt == nil)

        let renamed = try Load.decoder.decode(
            SessionPayloadEnvelope<ProjectRenameRequest.Response>.self,
            from: Fixture.data("project_rename_response", in: "workspaces")
        ).payload
        #expect(renamed.accepted)
        #expect(renamed.customName == "Mutation fixture")

        let cleared = try Load.decoder.decode(
            SessionPayloadEnvelope<ProjectRenameRequest.Response>.self,
            from: Fixture.data("project_rename_clear_response", in: "workspaces")
        ).payload
        #expect(cleared.accepted)
        #expect(cleared.customName == nil)

        let baseBranch = try Load.decoder.decode(
            SessionPayloadEnvelope<WorkspaceBaseBranchSetRequest.Response>.self,
            from: Fixture.data("workspace_base_branch_set_response", in: "workspaces")
        ).payload
        // The sandbox workspace is not a Paseo worktree; the captured response says so.
        #expect(baseBranch.accepted == false)
        #expect(baseBranch.error != nil)
    }
}
