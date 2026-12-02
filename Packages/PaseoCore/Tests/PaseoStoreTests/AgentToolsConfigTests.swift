import Foundation
import PaseoProtocol
import Testing

@testable import PaseoStore

/// The Agents page's tool switches, ported from upstream `agent-tools-config.test.ts`
/// (95cc11ab7b). A new host uses `daemon.tools`; an old one keeps the legacy switches.
@Suite
struct AgentToolsConfigTests {
    private func config(_ json: String) throws -> DaemonConfig {
        try JSONDecoder().decode(DaemonConfig.self, from: Data(json.utf8))
    }

    private let base =
        #"{"autoArchiveAfterMerge":false,"enableTerminalAgentHooks":false,"appendSystemPrompt":"""#

    @Test func toolsAreOnByDefault() throws {
        let empty = try config(base + "}")
        let legacyOn = try config(base + #","mcp":{"injectIntoAgents":true}}"#)
        #expect(AgentToolsConfig.isEnabled(empty))
        #expect(AgentToolsConfig.isEnabled(legacyOn))
        #expect(AgentToolsConfig.isEnabled(nil))
    }

    @Test func aLegacyHostThatTurnedInjectionOffKeepsToolsOff() throws {
        let legacyOff = try config(base + #","mcp":{"injectIntoAgents":false}}"#)
        #expect(!AgentToolsConfig.isEnabled(legacyOff))
    }

    @Test func toolsEnabledWinsOverTheLegacyFlag() throws {
        let config = try config(
            base + #","mcp":{"injectIntoAgents":false},"tools":{"enabled":true}}"#)
        #expect(AgentToolsConfig.isEnabled(config))
    }

    @Test func groupsDefaultToUpstreamsDefaults() throws {
        let state = AgentToolsConfig.resolve(
            config: try config(base + "}"), supportsToolsConfig: true)
        #expect(state.enabled)
        #expect(state.groups.orchestration)
        #expect(state.groups.schedules)
        #expect(state.groups.changeRequests)
        #expect(!state.groups.browser)
        #expect(state.supportsGroupControls)
    }

    @Test func browserFallsBackToTheLegacySwitchWhenGroupsAreAbsent() throws {
        let state = AgentToolsConfig.resolve(
            config: try config(base + #","browserTools":{"enabled":true}}"#),
            supportsToolsConfig: true)
        #expect(state.groups.browser)
    }

    @Test func groupSwitchesComeFromTheToolsBlock() throws {
        let state = AgentToolsConfig.resolve(
            config: try config(
                base
                    + #","tools":{"enabled":true,"groups":{"orchestration":false,"schedules":false,"changeRequests":false,"browser":true}}}"#),
            supportsToolsConfig: true)
        #expect(!state.groups.orchestration)
        #expect(!state.groups.schedules)
        #expect(!state.groups.changeRequests)
        #expect(state.groups.browser)
    }

    @Test func aLegacyHostOnlyControlsTheBrowserGroup() {
        #expect(AgentToolsConfig.resolve(config: nil, supportsToolsConfig: false)
            .supportsGroupControls == false)
        #expect(
            AgentToolsConfig.groupPatch(.browser, enabled: true, supportsToolsConfig: false)?
                .browserTools?.enabled == true)
        #expect(
            AgentToolsConfig.groupPatch(.orchestration, enabled: true, supportsToolsConfig: false)
                == nil)
    }

    @Test func theMasterPatchPicksTheHostsShape() throws {
        let newPatch = AgentToolsConfig.masterPatch(enabled: false, supportsToolsConfig: true)
        #expect(newPatch.tools?.enabled == false)
        #expect(newPatch.mcp == nil)

        let legacyPatch = AgentToolsConfig.masterPatch(enabled: false, supportsToolsConfig: false)
        #expect(legacyPatch.mcp?.injectIntoAgents == false)
        #expect(legacyPatch.tools == nil)
    }

    @Test func groupPatchesPickTheHostsShape() throws {
        let newPatch = AgentToolsConfig.groupPatch(
            .changeRequests, enabled: false, supportsToolsConfig: true)
        #expect(newPatch?.tools?.groups?.changeRequests == false)
        #expect(newPatch?.tools?.groups?.browser == nil)
        #expect(newPatch?.tools?.enabled == nil)

        let browserLegacy = AgentToolsConfig.groupPatch(
            .browser, enabled: true, supportsToolsConfig: false)
        #expect(browserLegacy?.browserTools?.enabled == true)
    }
}
