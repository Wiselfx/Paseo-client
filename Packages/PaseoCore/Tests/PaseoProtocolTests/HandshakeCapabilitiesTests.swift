import Foundation
import PaseoProtocol
import Testing

/// L3 Part A: what the hello advertises. The allow-list is upstream's `CLIENT_CAPS` wire strings
/// (packages/protocol/src/client-capabilities.ts, 23 entries) plus `voice`, which upstream defines
/// in the hello schema (packages/protocol/src/messages.ts:8118) and not in `CLIENT_CAPS`.
@Suite struct HandshakeCapabilitiesTests {
    /// Upstream wire names, copied from client-capabilities.ts.
    static let upstreamNames: Set<String> = [
        "terminal_chunked_replay",
        "binary_chunking_v1",
        "hello_rejection",
        "owned_subscriptions",
        "explicit_event_subscriptions",
        "all_providers",
        "selective_agent_timeline",
        "reasoning_merge_enum",
        "custom_mode_icons",
        "terminal_reflowable_snapshot",
        "provider_subagents",
        "projected_subagent_timeline",
        "project_updates",
        "compact_provider_snapshots",
        "provider_snapshot_references",
        "timeline_replacement_invalidation",
        "timeline_notifications",
        "plugin_timeline_items",
        "workspace_setup_observation",
        "plugin_binary_payloads",
        "workspace_setup_blocked",
        "background_agents",
        "browser_host",
        "voice",
        // daemon v0.18.0 (upstream 5f453a2f74)
        "timeline_provider_switches",
        "timeline_rewind_operations",
        "timeline_replacement_invalidation",
        "timeline_notifications",
        "workspace_setup_blocked",
    ]

    /// The exact set this client advertises today. Changing it is a protocol decision: update this
    /// list together with the audit table above `ClientCapabilities.implemented`.
    static let advertisedNames: Set<String> = [
        "hello_rejection",
        "terminal_chunked_replay",
        "provider_subagents",
        "projected_subagent_timeline",
        "owned_subscriptions",
        "workspace_setup_observation",
        "voice",        "timeline_replacement_invalidation",
        "timeline_notifications",
        "workspace_setup_blocked",
        // Renders the `provider_switch` marker; `timeline_rewind_operations` stays deferred.
        "timeline_provider_switches",
    ]

    @Test func advertisedNamesArePinned() {
        #expect(Set(ClientCapabilities.implemented.keys) == Self.advertisedNames)
        #expect(ClientCapabilities.implemented.values.allSatisfy { $0 })
    }

    @Test func everyAdvertisedNameIsAnUpstreamWireName() {
        for name in ClientCapabilities.implemented.keys {
            #expect(Self.upstreamNames.contains(name), "\(name) is not an upstream capability")
        }
    }

    @Test func theAllowListHasTheUpstreamCount() {
        // 25 CLIENT_CAPS entries in v0.18.0 (`timeline_provider_switches` and
        // `timeline_rewind_operations` added by 5f453a2f74) + `voice` (hello schema).
        #expect(Self.upstreamNames.count == 26)
    }

    @Test func helloCarriesEveryAdvertisedCapabilityAsTrue() throws {
        let hello = Hello(clientId: "client-1", appVersion: "0.1.0", credential: nil)
        let data = try JSONEncoder().encode(hello)
        let value = try JSONDecoder().decode(JSONValue.self, from: data)
        let capabilities = try #require(value["capabilities"])
        for name in ClientCapabilities.implemented.keys {
            #expect(capabilities[name] == .bool(true), "hello is missing \(name)")
        }
        guard case .object(let object) = capabilities else {
            Issue.record("hello capabilities is not a JSON object")
            return
        }
        #expect(Set(object.keys) == Self.advertisedNames)
    }

    /// Acceptance item 6: a 0.17.4 daemon must ignore the capability it has never heard of. Its
    /// hello schema (upstream `messages.ts` at the parent of 5f453a2f74) declares `capabilities`
    /// as `z.object({ …known keys… }).passthrough().optional()`, so unknown keys are ignored.
    /// zod cannot run from Swift; this pins the properties that keep the addition safe: the new
    /// value is still a boolean inside `capabilities` (a non-boolean under a known key would fail
    /// `z.boolean()`), and hello itself gained no field from advertising a capability.
    /// `clientInfo` is the unrelated connected-clients field (daemon v0.19.0) that is always sent.
    @Test func theProviderSwitchCapabilityIsAdditiveForA017Daemon() throws {
        let hello = Hello(clientId: "client-1", appVersion: "0.1.0", credential: nil)
        let data = try JSONEncoder().encode(hello)
        let decoded = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let root = try #require(decoded)
        let capabilities = try #require(root["capabilities"] as? [String: Any])
        #expect(capabilities["timeline_provider_switches"] as? Bool == true)
        #expect(capabilities.values.allSatisfy { $0 is Bool })
        #expect(
            Set(root.keys) == [
                "type", "clientId", "clientType", "protocolVersion", "appVersion",
                "capabilities", "clientInfo",
            ],
            "advertising a capability must not add a new hello field")
    }
}
