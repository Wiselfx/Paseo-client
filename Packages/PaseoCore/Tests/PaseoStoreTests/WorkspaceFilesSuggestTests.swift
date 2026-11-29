import Foundation
import PaseoKit
import PaseoProtocol
import Testing

@testable import PaseoStore

/// `WorkspaceFiles.suggest`: the Files filter's name search
/// (`packages/app/src/file-explorer/filter/internal/results.tsx`).
@Suite @MainActor
struct WorkspaceFilesSuggestTests {
    @Test func asksForFilesAndDirectoriesInTheWorkspace() async throws {
        let client = FakeDaemonClient()
        client.on(DirectorySuggestionsRequest.self) { request in
            #expect(request.query == "rep")
            #expect(request.cwd == "/tmp/fixture-sandbox")
            #expect(request.includeFiles == true)
            #expect(request.includeDirectories == true)
            #expect(request.limit == 100)
            #expect(request.matchMode == nil)
            return DirectorySuggestionsRequest.Response(
                requestId: "r", directories: ["data/nested"],
                entries: [
                    .init(path: "data/nested/report.csv", kind: .file),
                    .init(path: "data/nested", kind: .directory),
                ], error: nil)
        }

        let files = WorkspaceFiles(cwd: "/tmp/fixture-sandbox", client: client)
        let found = try await files.suggest("  rep  ", includeDirectories: true)

        #expect(
            found == [
                FileSuggestion(path: "data/nested/report.csv", isDirectory: false),
                FileSuggestion(path: "data/nested", isDirectory: true),
            ])
        // A read only: the Files page's own state is untouched.
        #expect(files.phase == .idle)
        #expect(files.entries.isEmpty)
    }

    @Test func anEmptyQueryAsksTheDaemonNothing() async throws {
        let client = FakeDaemonClient()
        let files = WorkspaceFiles(cwd: "/tmp/fixture-sandbox", client: client)

        let found = try await files.suggest("   ")
        #expect(found.isEmpty)
        #expect(client.requests(DirectorySuggestionsRequest.self).isEmpty)
    }

    @Test func aDaemonRefusalThrowsItsOwnText() async throws {
        let client = FakeDaemonClient()
        client.on(DirectorySuggestionsRequest.self) { _ in
            DirectorySuggestionsRequest.Response(
                requestId: "r", directories: [], entries: [], error: "Host disconnected")
        }

        let files = WorkspaceFiles(cwd: "/tmp/fixture-sandbox", client: client)

        await #expect(throws: PaseoStoreError.daemon(message: "Host disconnected")) {
            try await files.suggest("report")
        }
    }
}
