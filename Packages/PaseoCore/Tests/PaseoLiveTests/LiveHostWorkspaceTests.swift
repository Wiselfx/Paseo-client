import Foundation
import PaseoProtocol
import PaseoStore
import Testing

/// Files and terminals in a workspace the daemon created for a throwaway git repo.
@MainActor
extension LiveHostSuite {
    @Test("list files in a temp git repo")
    func listsFilesInTempGitRepo() async throws {
        let host = try await LiveHostConnection.open()
        defer { host.close() }

        let repo = try LiveHostRepo.make()
        let workspace = try await liveHostMakeWorkspace(host.session, repo: repo)
        let checkout = host.session.checkout(for: workspace)

        await checkout.files.list(nil)

        #expect(checkout.files.phase == .ready, "files phase \(checkout.files.phase)")
        let entries = checkout.files.entries
        let names = Set(entries.map(\.name))
        #expect(names.contains("README.md"), "entries: \(names.sorted())")
        #expect(names.contains("notes.txt"), "entries: \(names.sorted())")
        #expect(entries.first { $0.name == "README.md" }?.isDirectory == false)
        #expect(LiveHostRepo.canonical(URL(fileURLWithPath: checkout.files.cwd))
            == LiveHostRepo.canonical(repo))

        await host.session.closeCheckout(workspace.id)
    }

    @Test("create, attach, echo and kill a terminal")
    func createsAttachesEchoesAndKillsTerminal() async throws {
        let host = try await LiveHostConnection.open()
        defer { host.close() }

        let repo = try LiveHostRepo.make()
        let workspace = try await liveHostMakeWorkspace(host.session, repo: repo)
        let terminals = host.session.terminals
        await terminals.open(workspaceId: workspace.id, cwd: workspace.cwd)
        try await liveHostWait(for: "terminal restore modes") { terminals.isSupported }

        let createdTerminal = await terminals.createTerminal(
            in: workspace.id, cwd: workspace.cwd, name: "live-host")
        let terminal = try #require(
            createdTerminal,
            "createTerminal failed: \(terminals.error ?? "no reason")")

        let stream = await terminals.attach(
            terminal.id, size: TerminalSize(rows: 24, cols: 80))
        let sink = TerminalSink()
        let collector = Task { @MainActor in
            for await output in stream {
                switch output {
                case .output(let data): sink.append(data)
                case .exited: return
                case .replayBegin, .replayEnd: break
                }
            }
        }
        defer {
            collector.cancel()
            terminals.detach(terminal.id)
        }

        // The command line the shell echoes does not contain the contiguous marker; only the
        // command's output can produce it.
        terminals.sendInput("printf 'live-host-%s\\n' echo\r", to: terminal.id)
        try await liveHostWait(for: "the terminal echo", timeout: .seconds(20)) {
            sink.text.contains("live-host-echo")
        }

        let killed = await terminals.killTerminal(terminal.id)
        #expect(killed, "killTerminal failed: \(terminals.error ?? "no reason")")
        let stillListed = terminals.terminals(in: workspace.id).contains { $0.id == terminal.id }
        #expect(stillListed == false)
    }
}

/// Main-actor buffer for terminal bytes consumed by the attachment task.
@MainActor
private final class TerminalSink {
    private var data = Data()

    func append(_ chunk: Data) {
        data.append(chunk)
    }

    var text: String { String(decoding: data, as: UTF8.self) }
}
