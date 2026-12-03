import Foundation
import PaseoKit
import PaseoProtocol
import PaseoStore
import Testing

/// Environment contract between `.github/workflows/live-host.yml` and this target.
///
/// The workflow starts a real `@getpaseo/cli` daemon and exports the endpoint, the daemon's
/// local credential and whether local dictation models are ready. Without those variables the
/// suites are disabled, so an ordinary `swift test` never touches the network.
enum LiveHost {
    static var environment: [String: String] { ProcessInfo.processInfo.environment }

    static var urlString: String? {
        environment["PASEO_LIVE_TEST_URL"].flatMap { nonEmpty($0) }
    }

    static var credential: String? {
        environment["PASEO_LIVE_TEST_CREDENTIAL"].flatMap { nonEmpty($0) }
    }

    /// Set to "1" by the workflow only after the local speech model has finished downloading.
    static var dictationEnabled: Bool { environment["PASEO_LIVE_TEST_DICTATION"] == "1" }

    static var isConfigured: Bool { urlString != nil && credential != nil }

    static func endpoint() throws -> DaemonEndpoint {
        let raw = try #require(
            urlString, "PASEO_LIVE_TEST_URL is not set; run .github/workflows/live-host.yml")
        let token = try #require(
            credential,
            "PASEO_LIVE_TEST_CREDENTIAL is not set; run .github/workflows/live-host.yml")
        let url = try #require(URL(string: raw), "PASEO_LIVE_TEST_URL is not a URL: \(raw)")
        return DaemonEndpoint(url: url, credential: .localCredential(token))
    }

    private static func nonEmpty(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

/// One serialized suite for the whole live daemon. Tests live in extensions in the other files
/// so they can share the daemon without running concurrently; Swift Testing parallelizes across
/// suites, and one daemon with a speech worker is not a parallel test environment.
@Suite("Live host", .serialized, .enabled(if: LiveHost.isConfigured))
@MainActor
struct LiveHostSuite {}

enum LiveHostError: Error, CustomStringConvertible {
    case timeout(String)
    case git(String)

    var description: String {
        switch self {
        case .timeout(let what): "Timed out waiting for \(what)"
        case .git(let message): message
        }
    }
}

/// One connected client + `HostSession`, exactly the pair the app runs. Every test opens its
/// own connection (a fresh `clientId`), so a test cannot inherit another test's subscriptions.
@MainActor
final class LiveHostConnection {
    let connection: DaemonConnection
    let session: HostSession

    private init(connection: DaemonConnection, session: HostSession) {
        self.connection = connection
        self.session = session
    }

    static func open() async throws -> LiveHostConnection {
        let connection = DaemonConnection(
            endpoint: try LiveHost.endpoint(),
            clientId: "paseo-live-\(UUID().uuidString.prefix(8))",
            // Provider-aware floor: daemons hidden non-legacy providers from older clients.
            appVersion: paseoProviderAwareAppVersion)
        _ = try await connection.connect()
        let session = HostSession(client: connection)
        await session.start()
        return LiveHostConnection(connection: connection, session: session)
    }

    func close() {
        connection.disconnect()
    }
}

/// A throwaway git repository for workspace, file and terminal tests.
enum LiveHostRepo {
    static func make() throws -> URL {
        let root = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
            .appendingPathComponent("paseo-live-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data("# live host fixture\n".utf8)
            .write(to: root.appendingPathComponent("README.md"))
        try Data("listed by the live file test\n".utf8)
            .write(to: root.appendingPathComponent("notes.txt"))
        try git(["init", "-q"], in: root)
        try git(["config", "user.email", "live-host@example.invalid"], in: root)
        try git(["config", "user.name", "Live Host"], in: root)
        try git(["add", "README.md", "notes.txt"], in: root)
        try git(["commit", "-qm", "init"], in: root)
        return root
    }

    /// Resolves `/var` → `/private/var` on macOS so comparisons with the daemon's cwd match.
    static func canonical(_ url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private static func git(_ arguments: [String], in directory: URL) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["git"] + arguments
        process.currentDirectoryURL = directory
        let errorPipe = Pipe()
        process.standardError = errorPipe
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let data = errorPipe.fileHandleForReading.readDataToEndOfFile()
            let text = String(decoding: data, as: UTF8.self)
            throw LiveHostError.git("git \(arguments.joined(separator: " ")) failed: \(text)")
        }
    }
}

// MARK: - Polling helpers

/// Polls a main-actor condition until it holds. Swift Testing has no built-in deadline, and a
/// live daemon answers asynchronously, so every wait in this target goes through here.
@MainActor
func liveHostWait(
    for what: String, timeout: Duration = .seconds(30), _ condition: @MainActor () -> Bool
) async throws {
    let clock = ContinuousClock()
    let deadline = clock.now.advanced(by: timeout)
    while clock.now < deadline {
        if condition() { return }
        try await Task.sleep(for: .milliseconds(50))
    }
    if condition() { return }
    throw LiveHostError.timeout(what)
}

// MARK: - Workspace helpers

/// Registers `repo` as a project and opens a local workspace through the production directory
/// store, the same two calls the New-workspace sheet makes.
@MainActor
func liveHostMakeWorkspace(_ session: HostSession, repo: URL) async throws -> WorkspaceDescriptor {
    try await liveHostWait(for: "the workspace directory to load", timeout: .seconds(30)) {
        session.workspaceDirectory.hasLoaded
    }
    // macOS temporary directories live under the `/var` symlink; give the daemon the resolved
    // `/private/var` path so its workspace record matches what the tests compare.
    let addedProject = await session.workspaceDirectory.addProject(cwd: LiveHostRepo.canonical(repo))
    let project = try #require(
        addedProject,
        "addProject failed: \(session.workspaceDirectory.actionError ?? "no reason")")
    let createdWorkspace = await session.workspaceDirectory.createWorkspace(
        in: project, source: .local)
    let workspace = try #require(
        createdWorkspace,
        "createWorkspace failed: \(session.workspaceDirectory.actionError ?? "no reason")")
    return workspace
}

/// Loads the provider catalogue until `provider` is ready for creation, then returns its model
/// ids. The first snapshot can list providers as `loading`; the daemon pushes the probed one.
@MainActor
func liveHostWaitForProvider(
    _ session: HostSession, provider: String, cwd: String
) async throws -> [AgentModelDefinition] {
    await session.agentControl.loadCatalog(cwd: cwd)
    try await liveHostWait(
        for: "provider \(provider) to become available", timeout: .seconds(60)
    ) {
        session.agentControl.provider(provider)?.isAvailable == true
    }
    return session.agentControl.models(forProvider: provider)
}

// MARK: - Timeline helpers

/// All assistant text in the conversation, in order. Used to prove a live turn produced a reply.
func liveHostAssistantText(_ turns: [Turn]) -> String {
    var parts: [String] = []
    for turn in turns {
        for segment in turn.segments {
            guard case .prose(let row) = segment,
                case .assistantMessage(let message) = row.item
            else { continue }
            parts.append(message.text)
        }
    }
    return parts.joined(separator: "\n")
}
