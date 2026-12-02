import Foundation
import PaseoProtocol
import Testing

/// In-chat provider switching (upstream 5f453a2f74, daemon v0.18.0): the timeline marker, the
/// switch request/response, the client capability and `expectedProvider` on live settings.
@Suite struct ProviderSwitchWireTests {
    private func messageJSON<R: PaseoRequest>(_ request: R) throws -> [String: Any] {
        let data = try JSONEncoder().encode(SessionRequestEnvelope(request))
        let root = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        return try #require(root["message"] as? [String: Any])
    }

    // MARK: Timeline item

    @Test func providerSwitchItemDecodesEveryField() throws {
        let json = """
        {
          "type": "provider_switch",
          "fromProvider": "claude", "toProvider": "codex",
          "fromModel": "claude-opus-4", "toModel": null,
          "fromSessionId": "session-a", "toSessionId": "session-b",
          "context": {
            "includedItems": 42, "truncated": true,
            "charCount": 12345, "budgetChars": 20000,
            "omittedReasons": ["tail_window_limit", "char_budget"]
          }
        }
        """
        let item = try JSONDecoder().decode(TimelineItem.self, from: Data(json.utf8))
        guard case .providerSwitch(let marker) = item else {
            Issue.record("expected a provider_switch item")
            return
        }
        #expect(marker.fromProvider == "claude")
        #expect(marker.toProvider == "codex")
        #expect(marker.fromModel == "claude-opus-4")
        #expect(marker.toModel == nil)
        #expect(marker.fromSessionId == "session-a")
        #expect(marker.toSessionId == "session-b")
        let context = try #require(marker.context)
        #expect(context.includedItems == 42)
        #expect(context.truncated)
        #expect(context.charCount == 12345)
        #expect(context.budgetChars == 20000)
        #expect(context.omittedReasons == ["tail_window_limit", "char_budget"])
    }

    @Test func providerSwitchItemToleratesMissingOptionals() throws {
        let json = """
        {"type":"provider_switch","fromProvider":"pi","toProvider":"omp"}
        """
        let item = try JSONDecoder().decode(TimelineItem.self, from: Data(json.utf8))
        guard case .providerSwitch(let marker) = item else {
            Issue.record("expected a provider_switch item")
            return
        }
        #expect(marker.fromModel == nil)
        #expect(marker.context == nil)
    }

    // MARK: Request / response

    @Test func switchRequestEncodesTheWireShape() throws {
        let request = AgentProviderSwitchRequest(
            agentId: "agent-1", provider: "codex", text: "continue here",
            messageId: "msg-9", model: "gpt-5", modeId: "build",
            thinkingOptionId: "high", providerOptions: ["fast_mode": .bool(true)],
            images: [ImageAttachment(data: Data([1, 2, 3]), mimeType: "image/png")],
            attachments: [.text(.init(text: "context"))])
        let message = try messageJSON(request)
        #expect(message["type"] as? String == "agent.provider.switch.request")
        #expect(message["agentId"] as? String == "agent-1")
        #expect(message["provider"] as? String == "codex")
        #expect(message["model"] as? String == "gpt-5")
        #expect(message["modeId"] as? String == "build")
        #expect(message["thinkingOptionId"] as? String == "high")
        #expect(message["messageId"] as? String == "msg-9")
        #expect(message["text"] as? String == "continue here")
        let options = try #require(message["providerOptions"] as? [String: Any])
        #expect(options["fast_mode"] as? Bool == true)
        let images = try #require(message["images"] as? [[String: Any]])
        #expect(images.count == 1)
        #expect(images.first?["mimeType"] as? String == "image/png")
        let attachments = try #require(message["attachments"] as? [[String: Any]])
        #expect(attachments.count == 1)
        // An ordinary switch never asks the daemon to queue it.
        #expect(message["activeTurnBehavior"] == nil)
    }

    @Test func switchRequestQueuesOnlyWhenAsked() throws {
        let queued = AgentProviderSwitchRequest(
            agentId: "agent-1", provider: "codex", text: "after this turn",
            messageId: "msg-9", activeTurnBehavior: "queue")
        let queuedMessage = try messageJSON(queued)
        #expect(queuedMessage["activeTurnBehavior"] as? String == "queue")

        let immediate = AgentProviderSwitchRequest(
            agentId: "agent-1", provider: "codex", text: "now", messageId: "msg-10")
        let immediateMessage = try messageJSON(immediate)
        #expect(immediateMessage["activeTurnBehavior"] == nil)
    }

    @Test func switchResponseDecodesAcceptanceAndError() throws {
        let accepted = """
        {"requestId":"r","agentId":"agent-1","accepted":false,"error":"provider unavailable"}
        """
        let response = try JSONDecoder().decode(
            AgentProviderSwitchRequest.Response.self, from: Data(accepted.utf8))
        #expect(!response.accepted)
        #expect(response.error == "provider unavailable")
        #expect(response.agent == nil)

        let queued = """
        {"requestId":"r","agentId":"agent-1","accepted":true,
         "deliveryStatus":"queued","error":null}
        """
        let queuedResponse = try JSONDecoder().decode(
            AgentProviderSwitchRequest.Response.self, from: Data(queued.utf8))
        #expect(queuedResponse.accepted)
        #expect(queuedResponse.deliveryStatus == "queued")
    }

    // MARK: Capability

    @Test func theCapabilityNameMatchesUpstream() {
        #expect(providerSwitchTimelineCapability == "timeline_provider_switches")
        #expect(ClientCapabilities.timelineProviderSwitches == "timeline_provider_switches")
        #expect(ClientCapabilities.implemented["timeline_provider_switches"] == true)
        // Rewind operations are deferred and must never be advertised by this change.
        #expect(ClientCapabilities.implemented["timeline_rewind_operations"] == nil)
    }

    // MARK: expectedProvider

    @Test func settingsRequestsCarryExpectedProviderOnlyWhenGiven() throws {
        let mode = try messageJSON(
            SetAgentModeRequest(agentId: "a", modeId: "plan", expectedProvider: "claude"))
        #expect(mode["expectedProvider"] as? String == "claude")

        let plainMode = try messageJSON(SetAgentModeRequest(agentId: "a", modeId: "plan"))
        #expect(plainMode["expectedProvider"] == nil)

        let model = try messageJSON(
            SetAgentModelRequest(agentId: "a", modelId: nil, expectedProvider: "claude"))
        #expect(model["expectedProvider"] as? String == "claude")
        #expect(model["modelId"] as? NSNull != nil, "the nullable model key stays present")

        let thinking = try messageJSON(
            SetAgentThinkingRequest(agentId: "a", thinkingOptionId: "high", expectedProvider: "codex"))
        #expect(thinking["expectedProvider"] as? String == "codex")

        let feature = try messageJSON(
            SetAgentFeatureRequest(
                agentId: "a", featureId: "fast_mode", value: .bool(true),
                expectedProvider: "codex"))
        #expect(feature["expectedProvider"] as? String == "codex")

        let config = try messageJSON(
            AgentConfigApplyRequest(
                agentId: "a",
                config: AgentConfigApply(modelId: "gpt-5", modeId: "build"),
                expectedProvider: "codex"))
        #expect(config["expectedProvider"] as? String == "codex")
        let bundle = try #require(config["config"] as? [String: Any])
        #expect(bundle["modelId"] as? String == "gpt-5")
        #expect(bundle["modeId"] as? String == "build")
    }
}
