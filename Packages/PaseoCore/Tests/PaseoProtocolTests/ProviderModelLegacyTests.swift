import Foundation
import PaseoProtocol
import Testing

/// `AgentModelDefinition.legacy`: the host marks previous releases so pickers can fold them
/// (upstream 9815d68f3b). Hosts before 0.18.x never send it, so an absent key must read as nil.
struct ProviderModelLegacyTests {
    private static func models(_ json: String) throws -> [AgentModelDefinition] {
        try JSONDecoder().decode([AgentModelDefinition].self, from: Data(json.utf8))
    }

    @Test func legacyDecodesPresentAbsentAndFalse() throws {
        let models = try Self.models(
            """
            [
              {"provider":"claude","id":"older","label":"Older","legacy":true},
              {"provider":"claude","id":"current","label":"Current"},
              {"provider":"claude","id":"explicit","label":"Explicit","legacy":false}
            ]
            """)
        #expect(models[0].legacy == true)
        #expect(models[1].legacy == nil)
        #expect(models[2].legacy == false)
    }

    @Test func legacyDoesNotDisturbTheOtherFields() throws {
        let model = try #require(
            Self.models(
                """
                [{"provider":"claude","id":"older","label":"Older","legacy":true,
                  "isDefault":false,"thinkingOptions":[{"id":"low","label":"Low"}]}]
                """).first)
        #expect(model.id == "older")
        #expect(model.isDefault == false)
        #expect(model.thinkingOptions?.map(\.id) == ["low"])
    }
}
