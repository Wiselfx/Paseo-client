import Foundation
import PaseoKit
import PaseoProtocol
import PaseoStore
import Testing

/// Connection and directory tests against a real daemon. The first test proves the hello
/// handshake, local-credential admission and `server_info` decoding; the second proves the
/// project/workspace directory and the production create-workspace path.
@MainActor
extension LiveHostSuite {
    @Test("connect, hello and server info")
    func connectHelloAndServerInfo() async throws {
        let connection = DaemonConnection(
            endpoint: try LiveHost.endpoint(),
            clientId: "paseo-live-connection-\(UUID().uuidString.prefix(8))",
            appVersion: paseoProviderAwareAppVersion)
        defer { connection.disconnect() }

        let info = try await connection.connect()

        #expect(!info.serverId.isEmpty)
        // The workflow installs this exact daemon. A new version needs a deliberate bump here
        // and in the workflow, so the live suite cannot silently drift.
        #expect(info.version == "0.17.4", "daemon version \(info.version ?? "nil")")
        #expect(info.protocolVersion == paseoProtocolVersion)
        #expect(info.hasFeature("providersSnapshot"))
        #expect(info.hasFeature("terminal-restore-modes"))
        #expect(info.capabilities?.voice?.dictation != nil)
        #expect(connection.endpoint.url.path == "/ws")
    }

    @Test("projects and workspaces list through the directory subscription")
    func listsProjectsAndWorkspaces() async throws {
        let host = try await LiveHostConnection.open()
        defer { host.close() }

        let repo = try LiveHostRepo.make()
        let workspace = try await liveHostMakeWorkspace(host.session, repo: repo)

        #expect(LiveHostRepo.canonical(URL(fileURLWithPath: workspace.cwd))
            == LiveHostRepo.canonical(repo))

        try await liveHostWait(for: "the new workspace in the directory") {
            host.session.workspaceDirectory.workspaces.contains { $0.id == workspace.id }
        }
        let directory = host.session.workspaceDirectory
        #expect(directory.hasLoaded)
        #expect(directory.projects.contains { $0.projectId == workspace.projectId })
        #expect(directory.groups.contains { group in
            group.project.projectId == workspace.projectId
                && group.workspaces.contains { $0.id == workspace.id }
        })
        #expect(host.session.serverInfo != nil)
    }
}
