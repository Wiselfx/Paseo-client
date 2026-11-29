import Foundation
import PaseoProtocol
import Testing

/// `skills.selection` rides the daemon config as raw JSON; decode it leniently and hide it when
/// absent. The selection also travels in the `agent.skills.save_selection.request` payload, so it
/// encodes with the daemon's `mode` discriminant.
@Suite struct SkillsTests {
    private func config(from json: String) throws -> DaemonConfig {
        try JSONDecoder().decode(DaemonConfig.self, from: Data(json.utf8))
    }

    @Test func selectionAllDecodes() throws {
        let config = try config(from: """
        {"skills": {"selection": {"mode": "all"}}}
        """)
        #expect(config.skillsSelection == .all)
        #expect(config.skillsSelection?.label == "All skills")
    }

    @Test func selectionCustomDecodesWithIds() throws {
        let config = try config(from: """
        {"skills": {"selection": {"mode": "custom", "skills": ["paseo", "worktrees"]}}}
        """)
        #expect(config.skillsSelection == .custom(["paseo", "worktrees"]))
        #expect(config.skillsSelection?.label == "Custom (2 selected)")
    }

    @Test func selectionCustomWithNonStringIdsDropsThem() throws {
        let config = try config(from: """
        {"skills": {"selection": {"mode": "custom", "skills": ["paseo", 42, true]}}}
        """)
        #expect(config.skillsSelection == .custom(["paseo"]))
    }

    @Test func missingSkillsFieldIsNil() throws {
        let config = try config(from: "{}")
        #expect(config.skillsSelection == nil)
    }

    @Test func missingSelectionIsNil() throws {
        let config = try config(from: #"{"skills": {}}"#)
        #expect(config.skillsSelection == nil)
    }

    @Test func unknownModeIsNil() throws {
        let config = try config(from: """
        {"skills": {"selection": {"mode": "everything"}}}
        """)
        #expect(config.skillsSelection == nil)
    }

    @Test func skillsWithNonStandardShapesDoNotCrash() throws {
        let config = try config(from: #"{"skills": ["not", "an", "object"]}"#)
        #expect(config.skillsSelection == nil)
    }

    /// `AgentSkillSelectionSchema` on the wire: `{"mode":"all"}` or
    /// `{"mode":"custom","skills":[…]}`, and an unknown mode reads as `all` like the daemon.
    @Test func selectionRoundTripsOnTheWire() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let decoder = JSONDecoder()

        let all = try encoder.encode(AgentSkillSelection.all)
        #expect(String(decoding: all, as: UTF8.self) == #"{"mode":"all"}"#)
        #expect(try decoder.decode(AgentSkillSelection.self, from: all) == .all)

        let custom = try encoder.encode(AgentSkillSelection.custom(["paseo", "worktrees"]))
        #expect(
            String(decoding: custom, as: UTF8.self)
                == #"{"mode":"custom","skills":["paseo","worktrees"]}"#)
        #expect(
            try decoder.decode(AgentSkillSelection.self, from: custom)
                == .custom(["paseo", "worktrees"]))

        let unknown = try decoder.decode(
            AgentSkillSelection.self, from: Data(#"{"mode":"everything"}"#.utf8))
        #expect(unknown == .all)
    }

    /// The save request carries the selection flat next to `requestId`, with `confirmedRemovals`
    /// only when there is something to confirm (`AgentSkillsSaveSelectionRequestSchema`).
    @Test func saveSelectionRequestEncodes() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]

        let plain = try encoder.encode(
            AgentSkillsSaveSelectionRequest(selection: .all))
        #expect(
            String(decoding: plain, as: UTF8.self)
                == #"{"requestId":"","selection":{"mode":"all"}}"#)

        let confirmed = try encoder.encode(
            AgentSkillsSaveSelectionRequest(
                selection: .custom(["paseo"]), confirmedRemovals: ["worktrees"]))
        #expect(
            String(decoding: confirmed, as: UTF8.self)
                == #"{"confirmedRemovals":["worktrees"],"requestId":"","selection":{"mode":"custom","skills":["paseo"]}}"#)
    }

    /// The status payload: an unknown op kind and state must not fail the whole decode, or one
    /// newer daemon feature would hide the skills row.
    @Test func statusDecodesLeniently() throws {
        let json = """
            {"requestId":"r","state":"drift","ops":[
              {"kind":"add","name":"paseo"},{"kind":"rewrite","name":"paseo-help"}
            ],"available":["paseo"],"installed":["paseo"],"selection":{"mode":"custom","skills":["paseo"]}}
            """
        let response = try JSONDecoder().decode(
            AgentSkillsStatusResponse.self, from: Data(json.utf8))

        #expect(response.requestId == "r")
        #expect(response.status.state == .drift)
        #expect(response.status.ops.count == 2)
        #expect(response.status.ops[0].kind == .add)
        #expect(response.status.ops[1].kind == .unknown("rewrite"))
        #expect(response.status.selection == .custom(["paseo"]))
    }
}
