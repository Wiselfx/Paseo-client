import Foundation
import PaseoProtocol
import Testing

@Suite
struct TerminalProfilesTests {
    // MARK: Defaults

    @Test func defaultsShipTheUpstreamProfiles() {
        let ids = TerminalProfiles.defaults.map(\.id)
        #expect(ids == ["claude", "codex", "opencode", "pi"])
        #expect(TerminalProfiles.defaults.allSatisfy { TerminalProfiles.takesPrompt($0) })
        #expect(TerminalProfiles.defaults.allSatisfy { $0.icon == $0.id })
    }

    @Test func absentConfigResolvesToDefaultsAndAnExplicitEmptyListStaysEmpty() {
        #expect(TerminalProfiles.resolve(nil) == TerminalProfiles.defaults)
        #expect(TerminalProfiles.resolve([]).isEmpty)
    }

    // MARK: Launch substitution

    @Test func resolveLaunchDropsThePromptOnlyArgWhenThePromptIsEmpty() {
        for profile in TerminalProfiles.defaults {
            let launch = TerminalProfiles.resolveLaunch(profile, prompt: "")
            #expect(launch.command == profile.command)
            #expect(launch.args.isEmpty)
        }
    }

    @Test func resolveLaunchSubstitutesThePromptVerbatim() {
        let profile = TerminalProfile(
            id: "p", name: "Agent", command: "agent-cli",
            args: [TerminalProfiles.promptSentinel])
        let launch = TerminalProfiles.resolveLaunch(profile, prompt: "fix the bug")
        #expect(
            launch
                == TerminalProfileLaunch(
                    name: "Agent", command: "agent-cli", args: ["fix the bug"]))
    }

    @Test func resolveLaunchKeepsAnEmbeddedSentinelWhenEmpty() {
        let profile = TerminalProfile(
            id: "p", name: "Sh", command: "sh",
            args: ["-c", "echo \(TerminalProfiles.promptSentinel)"])
        let launch = TerminalProfiles.resolveLaunch(profile, prompt: "")
        #expect(launch.args == ["-c", "echo "])
    }

    // MARK: Read-time adoption

    @Test func resolutionAdoptsTheSentinelForABareShippedDefault() {
        let persisted = [TerminalProfile(id: "claude", name: "Claude Code", command: "claude", icon: "claude")]
        let resolved = TerminalProfiles.resolve(persisted)
        #expect(resolved.first?.args == [TerminalProfiles.promptSentinel])
    }

    @Test func resolutionAdoptsByCommandEvenWithAGeneratedID() {
        let persisted = [
            TerminalProfile(id: "profile_173", name: "Codex", command: "codex", args: ["--yolo"])
        ]
        let resolved = TerminalProfiles.resolve(persisted)
        #expect(resolved.first?.args == ["--yolo", TerminalProfiles.promptSentinel])
    }

    @Test func resolutionAdoptsForAbsoluteAndWindowsPaths() {
        let persisted = [
            TerminalProfile(id: "a", name: "Codex", command: "/usr/local/bin/codex"),
            TerminalProfile(
                id: "b", name: "Claude", command: "C:\\Program Files\\nodejs\\claude.cmd"),
        ]
        let resolved = TerminalProfiles.resolve(persisted)
        #expect(resolved[0].args == [TerminalProfiles.promptSentinel])
        #expect(resolved[1].args == [TerminalProfiles.promptSentinel])
    }

    @Test func resolutionUsesTheRightPromptFormPerCommand() {
        let persisted = [TerminalProfile(id: "a", name: "OpenCode", command: "opencode")]
        let resolved = TerminalProfiles.resolve(persisted)
        #expect(resolved.first?.args == ["--prompt=\(TerminalProfiles.promptSentinel)"])
    }

    @Test func resolutionDoesNotAdoptWhenAPositionalSubcommandExists() {
        let persisted = TerminalProfile(
            id: "a", name: "Codex", command: "codex", args: ["--profile", "work", "login"])
        #expect(TerminalProfiles.resolve([persisted]) == [persisted])
    }

    @Test func resolutionAdoptsWhenGlobalOptionsAreTheOnlyArgs() {
        let persisted = TerminalProfile(
            id: "a", name: "Codex", command: "codex", args: ["--profile", "work"])
        let resolved = TerminalProfiles.resolve([persisted])
        #expect(resolved.first?.args == ["--profile", "work", TerminalProfiles.promptSentinel])
    }

    @Test func resolutionLeavesUnknownCommandsAlone() {
        let persisted = [TerminalProfile(id: "a", name: "Zsh", command: "zsh")]
        #expect(TerminalProfiles.resolve(persisted) == persisted)
    }

    // MARK: Wire

    @Test func daemonConfigDecodesTerminalProfiles() throws {
        let json = #"""
        {
          "terminalProfiles": [
            {"id": "claude", "name": "Claude Code", "command": "claude", "args": ["{{{prompt}}}"], "icon": "claude"}
          ]
        }
        """#
        let config = try JSONDecoder().decode(DaemonConfig.self, from: Data(json.utf8))
        #expect(config.terminalProfiles?.count == 1)
        #expect(config.terminalProfiles?.first?.args == [TerminalProfiles.promptSentinel])
    }

    @Test func configPatchEncodesTheWholeTerminalProfileList() throws {
        var patch = DaemonConfigPatch()
        patch.terminalProfiles = [
            TerminalProfile(
                id: "claude", name: "Claude Code", command: "claude",
                args: [TerminalProfiles.promptSentinel], icon: "claude")
        ]
        let data = try JSONEncoder().encode(patch)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let profiles = try #require(object["terminalProfiles"] as? [[String: Any]])
        #expect(profiles.count == 1)
        #expect((profiles.first?["command"] as? String) == "claude")
    }
}
