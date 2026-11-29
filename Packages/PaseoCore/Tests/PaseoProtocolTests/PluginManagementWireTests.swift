import Foundation
import PaseoProtocol
import Testing

/// The plugin source-reference grammar and plugin management wire shapes. The parser cases mirror
/// `packages/protocol/src/plugin-source-reference.test.ts`; the wire cases mirror
/// `messages.plugins.test.ts`.
@Suite struct PluginManagementWireTests {
    private func messageJSON<R: PaseoRequest>(_ request: R) throws -> [String: Any] {
        let data = try JSONEncoder().encode(SessionRequestEnvelope(request))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(root["type"] as? String == "session")
        return try #require(root["message"] as? [String: Any])
    }

    private func decodePayload<T: Decodable & Sendable>(
        _ type: String, _ json: String, as: T.Type
    ) throws -> T {
        let envelope = """
        {"type":"session","message":{"type":"\(type)","payload":\(json)}}
        """
        return try JSONDecoder().decode(
            SessionPayloadEnvelope<T>.self, from: Data(envelope.utf8)).payload
    }

    // MARK: - Source references

    @Test func explicitDirectoryShapesAreDirectoryInstallTargets() {
        let directories = [
            ".", "..", "./owner/slug", "../owner/slug", "/owner/slug", "~/owner/slug", "~",
            "C:\\", "C:/", #"D:\plugins\repository"#, "D:/plugins/repository",
            #"\\server\share"#, #"\\server\share\plugins\review"#, #".\plugins\review"#,
            #"..\plugins\review"#,
        ]
        for source in directories {
            let plain = PluginSources.parseReference(source)
            #expect(plain.kind == .directory, "expected directory for \(source)")
            #expect(plain.source == source)
            #expect(plain.pluginPath == nil)

            let withPath = PluginSources.parseReference("\(source):plugins/review")
            #expect(withPath.kind == .directory, "expected directory for \(source):plugins/review")
            #expect(withPath.source == source)
            #expect(withPath.pluginPath == "plugins/review")
        }
    }

    @Test func managedReferencesSplitThePluginPath() {
        let cases: [(reference: String, source: String, pluginPath: String?)] = [
            ("npm:review@1.2.0:nested", "npm:review@1.2.0", "nested"),
            ("npm:review@^1.2.0", "npm:review@^1.2.0", nil),
            ("npm:@team/review@next:plugins/main", "npm:@team/review@next", "plugins/main"),
            ("github:owner/repository", "github:owner/repository", nil),
            (
                "git:git@example.test:owner/repository.git",
                "git:git@example.test:owner/repository.git", nil
            ),
            ("git:file:///repo:plugins/main", "git:file:///repo", "plugins/main"),
            ("plugins.example.com:8443/owner/slug", "plugins.example.com:8443/owner/slug", nil),
            ("owner/repository", "owner/repository", nil),
            ("plugins/foo", "plugins/foo", nil),
            ("owner/repository:plugins/review", "owner/repository", "plugins/review"),
            (
                "https://example.test:8443/owner/repository.git",
                "https://example.test:8443/owner/repository.git", nil
            ),
            (
                "https://example.test:8443/owner/repository.git:plugins/review",
                "https://example.test:8443/owner/repository.git", "plugins/review"
            ),
            (
                "git@example.test:owner/repository.git",
                "git@example.test:owner/repository.git", nil
            ),
            (
                "git@example.test:owner/repository.git:plugins/review",
                "git@example.test:owner/repository.git", "plugins/review"
            ),
            ("file:///D:/plugins/repository", "file:///D:/plugins/repository", nil),
            (
                "file:///D:/plugins/repository:plugins/review",
                "file:///D:/plugins/repository", "plugins/review"
            ),
        ]
        for entry in cases {
            let parsed = PluginSources.parseReference(entry.reference)
            #expect(parsed.kind == .managed, "expected managed for \(entry.reference)")
            #expect(parsed.source == entry.source, "source for \(entry.reference)")
            #expect(parsed.pluginPath == entry.pluginPath, "path for \(entry.reference)")
        }
    }

    @Test func registryIDsResolveWithoutTreatingExplicitSourcesAsIDs() {
        #expect(
            PluginSources.parseRegistryReference("omercnet/dracula")
                == PluginRegistryIdentity(url: "https://plugins.paseo.sh", id: "omercnet/dracula"))
        #expect(
            PluginSources.parseRegistryReference(
                "acme/plugin", defaultURL: "https://internal.example/registry/")
                == PluginRegistryIdentity(url: "https://internal.example/registry", id: "acme/plugin"))
        #expect(
            PluginSources.parseRegistryReference("internal.example:8443/acme/plugin")
                == PluginRegistryIdentity(url: "https://internal.example:8443", id: "acme/plugin"))
        // A default port is dropped, as JS `URL.origin` does.
        #expect(
            PluginSources.parseRegistryReference("internal.example:443/acme/plugin")
                == PluginRegistryIdentity(url: "https://internal.example", id: "acme/plugin"))
        #expect(PluginSources.parseRegistryReference("github:acme/plugin") == nil)
        #expect(PluginSources.parseRegistryReference("npm:@acme/plugin") == nil)
    }

    @Test func installationsReadBackAsTheDirectorySourceLine() {
        let npm = PluginInstallation(
            identity: .npm(packageName: "@acme/review", pluginPath: ".", registry: nil),
            currentRevision: "1.2.0")
        #expect(PluginSources.formatInstallation(npm) == "npm:@acme/review · 1.2.0")

        let git = PluginInstallation(
            identity: .git(
                remote: "git@example.test:owner/repo.git", pluginPath: "plugins/review",
                registry: nil),
            currentRevision: String(repeating: "a", count: 40))
        #expect(
            PluginSources.formatInstallation(git)
                == "git:git@example.test:owner/repo.git:plugins/review · aaaaaaaaaaaa")

        let local = PluginInstallation(
            identity: .directory(path: "/plugins/review"), currentRevision: nil)
        #expect(PluginSources.formatInstallation(local) == "/plugins/review")
    }

    // MARK: - Wire

    @Test func sourceInstallRequestCarriesTheReferenceAndOmitsEmptyFields() throws {
        let message = try messageJSON(
            PluginSourceInstallRequest(source: "owner/repository", ref: "main"))
        #expect(message["type"] as? String == "plugin.source.install.request")
        #expect(message["source"] as? String == "owner/repository")
        #expect(message["ref"] as? String == "main")
        #expect(message["id"] == nil)
        #expect(message["pluginPath"] == nil)
    }

    @Test func pluginListResponseDecodesNpmAndRegistryInstallations() throws {
        let response = try decodePayload(
            "plugin.list.response",
            #"""
            {"requestId":"r","plugins":[
              {"id":"review","name":"Review","path":"/plugins/review","enabled":true,"status":"running",
               "installation":{"identity":{"kind":"npm","packageName":"@acme/review","pluginPath":"."},
                               "currentRevision":"1.2.0"}},
              {"id":"listed","path":"/plugins/listed","enabled":false,"status":"disabled",
               "installation":{"identity":{"kind":"git","remote":"https://example.test/repo.git","pluginPath":".","registry":{"url":"https://plugins.paseo.sh","id":"acme/listed"}},"currentRevision":"0123456789abcdef0123456789abcdef01234567"}},
              {"id":"odd","path":"/plugins/odd","enabled":true,"status":"sleeping"}
            ]}
            """#,
            as: PluginListRequest.Response.self)
        #expect(response.plugins.count == 3)
        #expect(response.plugins[0].displayName == "Review")
        #expect(response.plugins[0].installation?.identity.kind == "npm")
        #expect(response.plugins[0].installedListingID == nil)
        #expect(response.plugins[1].installedListingID == "acme/listed")
        #expect(response.plugins[2].status == .unknown)
    }

    @Test func removeResponseCarriesOnlyTheRequestID() throws {
        let response = try decodePayload(
            "plugin.remove.response", #"{"requestId":"r-2"}"#,
            as: PluginRemoveRequest.Response.self)
        #expect(response.requestId == "r-2")
    }

    // MARK: - Logs

    @Test func logsRequestNamesThePlugin() throws {
        let message = try messageJSON(PluginLogsGetRequest(pluginId: "review"))
        #expect(message["type"] as? String == "plugin.logs.get.request")
        #expect(message["pluginId"] as? String == "review")
    }

    /// The tail is oldest first and `sequence` identifies the line. A stream this app does not
    /// know keeps its line instead of failing the whole response.
    @Test func logsResponseDecodesEntriesAndUnknownStreams() throws {
        let response = try decodePayload(
            "plugin.logs.get.response",
            #"""
            {"requestId":"r","pluginId":"review","entries":[
              {"sequence":7,"timestamp":"2026-08-16T12:00:00.000Z","stream":"stderr","message":"failed to connect"},
              {"sequence":8,"timestamp":"2026-08-16T12:00:01.000Z","stream":"stdout","message":"ready"},
              {"sequence":9,"timestamp":"2026-08-16T12:00:02.000Z","stream":"stdin","message":"odd"}
            ]}
            """#,
            as: PluginLogsGetRequest.Response.self)
        #expect(response.pluginId == "review")
        #expect(response.entries.map(\.sequence) == [7, 8, 9])
        #expect(response.entries[0].stream == .stderr)
        #expect(response.entries[1].stream == .stdout)
        #expect(response.entries[2].stream == .unknown)
    }
}
