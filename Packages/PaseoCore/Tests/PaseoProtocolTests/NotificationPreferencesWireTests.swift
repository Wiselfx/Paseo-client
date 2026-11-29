import Foundation
import PaseoProtocol
import Testing

/// Covers the wire model for per-device notification preferences
/// (protocol/src/notification-preferences.ts) and its attachment to `register_push_token`.
@Suite
struct NotificationPreferencesWireTests {
    @Test func defaultsMatchUpstream() {
        let preferences = NotificationPreferences.default
        #expect(preferences.enabled)
        #expect(preferences.events.agentPermission)
        #expect(preferences.events.agentError)
        #expect(!preferences.events.agentFinished)
        #expect(preferences.events.terminalNeedsInput)
        #expect(!preferences.events.terminalFinished)
        #expect(preferences.plugins.enabled)
        #expect(preferences.plugins.muted.isEmpty)
    }

    @Test func registerPushTokenOmitsPreferencesWhenNil() throws {
        let message = RegisterPushToken(token: "ExponentPushToken[legacy]")
        let object = try encodedObject(message)

        #expect(object["token"] as? String == "ExponentPushToken[legacy]")
        #expect(object["preferences"] == nil)
    }

    @Test func registerPushTokenEncodesTheFullPreferencesShape() throws {
        var preferences = NotificationPreferences(
            enabled: false,
            plugins: NotificationPreferences.Plugins(muted: ["beta", "alpha"]))
        preferences.events.agentFinished = true

        let message = RegisterPushToken(token: "ExponentPushToken[phone]", preferences: preferences)
        let object = try encodedObject(message)

        let sent = try #require(object["preferences"] as? [String: Any])
        #expect(sent["enabled"] as? Bool == false)
        let events = try #require(sent["events"] as? [String: Any])
        #expect(events["agentPermission"] as? Bool == true)
        #expect(events["agentError"] as? Bool == true)
        #expect(events["agentFinished"] as? Bool == true)
        #expect(events["terminalNeedsInput"] as? Bool == true)
        #expect(events["terminalFinished"] as? Bool == false)
        let plugins = try #require(sent["plugins"] as? [String: Any])
        #expect(plugins["enabled"] as? Bool == true)
        #expect(plugins["muted"] as? [String] == ["alpha", "beta"])
    }

    @Test func decodingFillsMissingFieldsAndNormalizesMuted() throws {
        let json = """
            {"enabled": false, "events": {"agentFinished": true},
             "plugins": {"muted": [" beta ", "", "alpha", "beta", "  "]}}
            """
        let decoded = try JSONDecoder().decode(
            NotificationPreferences.self, from: Data(json.utf8))

        #expect(!decoded.enabled)
        #expect(decoded.events.agentPermission, "a missing event keeps its default")
        #expect(decoded.events.agentError)
        #expect(decoded.events.agentFinished, "an explicit event overrides the default")
        #expect(decoded.events.terminalNeedsInput)
        #expect(!decoded.events.terminalFinished)
        #expect(decoded.plugins.enabled, "a missing plugins.enabled keeps its default")
        #expect(decoded.plugins.muted == ["alpha", "beta"], "trimmed, empty-free, unique, sorted")
    }

    @Test func blankPreferencesDecodeToTheDefaults() throws {
        let decoded = try JSONDecoder().decode(
            NotificationPreferences.self, from: Data("{}".utf8))
        #expect(decoded == NotificationPreferences.default)
    }

    @Test func malformedFieldsFallBackWithoutFailingTheObject() throws {
        let json = """
            {"enabled": "yes", "events": [],
             "plugins": {"enabled": 3, "muted": ["alpha", 7, null, "beta"]}}
            """
        let decoded = try JSONDecoder().decode(
            NotificationPreferences.self, from: Data(json.utf8))

        #expect(decoded.enabled, "a non-boolean master switch keeps the default")
        #expect(decoded.events == NotificationPreferences.Events(), "a non-object events block is ignored")
        #expect(decoded.plugins.enabled, "a non-boolean plugins.enabled keeps the default")
        #expect(decoded.plugins.muted == ["alpha", "beta"], "non-string muted entries are dropped")
    }

    @Test func shouldDeliverFollowsTheMatchingEventSwitch() {
        var preferences = NotificationPreferences.default
        #expect(preferences.shouldDeliver(.agent(.permission)))
        #expect(preferences.shouldDeliver(.agent(.error)))
        #expect(!preferences.shouldDeliver(.agent(.finished)))
        #expect(preferences.shouldDeliver(.terminal(.needsInput)))
        #expect(!preferences.shouldDeliver(.terminal(.finished)))
        #expect(preferences.shouldDeliver(.plugin(pluginId: "alpha")))

        preferences.events.agentPermission = false
        preferences.events.terminalNeedsInput = false
        #expect(!preferences.shouldDeliver(.agent(.permission)))
        #expect(!preferences.shouldDeliver(.terminal(.needsInput)))
        #expect(preferences.shouldDeliver(.agent(.error)), "other events are untouched")
    }

    @Test func shouldDeliverHonoursThePluginSwitches() {
        var preferences = NotificationPreferences.default
        preferences.plugins.muted = ["alpha"]
        #expect(!preferences.shouldDeliver(.plugin(pluginId: "alpha")))
        #expect(preferences.shouldDeliver(.plugin(pluginId: "beta")))

        preferences.plugins.enabled = false
        #expect(!preferences.shouldDeliver(.plugin(pluginId: "beta")))
    }

    @Test func masterSwitchOffStopsEveryEvent() {
        var preferences = NotificationPreferences.default
        preferences.enabled = false
        #expect(!preferences.shouldDeliver(.agent(.permission)))
        #expect(!preferences.shouldDeliver(.agent(.error)))
        #expect(!preferences.shouldDeliver(.terminal(.needsInput)))
        #expect(!preferences.shouldDeliver(.plugin(pluginId: "alpha")))
    }

    private func encodedObject<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
