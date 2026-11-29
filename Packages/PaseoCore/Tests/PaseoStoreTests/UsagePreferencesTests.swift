import Foundation
import PaseoProtocol
import Testing

@testable import PaseoStore

/// Upstream `cards.test.ts`, `preferences.test.ts` and `pinned.test.ts` ported into Core: the card
/// order, a host-hinted-off account, the sidebar's pinned selection, and that every choice
/// survives a save and reload.
@Suite
struct UsagePreferencesTests {
    // MARK: Fixtures

    /// The memberwise initializer of `ProviderUsageWindow` is not public, so the tests build one
    /// the way the app receives it: decoded from the host's JSON.
    private func window(
        _ id: String, _ label: String, summary: Bool = false, usedPct: Double? = nil
    ) throws -> ProviderUsageWindow {
        var fields: [String: Any] = ["id": id, "label": label]
        if summary { fields["summary"] = true }
        if let usedPct { fields["usedPct"] = usedPct }
        let data = try JSONSerialization.data(withJSONObject: fields)
        return try JSONDecoder().decode(ProviderUsageWindow.self, from: data)
    }

    private func report(
        _ sourceId: String,
        _ sourceLabel: String,
        account: String? = nil,
        defaultEnabled: Bool? = nil,
        windows: [ProviderUsageWindow] = []
    ) -> UsageReportEntry {
        UsageReportEntry(
            id: "\(sourceId):\(account ?? "default")",
            accountLabel: account,
            fetchedAt: "2026-01-01T00:00:00.000Z",
            sourceId: sourceId,
            sourceLabel: sourceLabel,
            report: .available(AvailableUsageReport(windows: windows)),
            defaultEnabled: defaultEnabled)
    }

    private func weekly(_ usedPct: Double = 40) throws -> [ProviderUsageWindow] {
        [try window("weekly", "Weekly", summary: true, usedPct: usedPct)]
    }

    private static func ids(_ reports: [UsageReportEntry]) -> [String] {
        reports.map(\.id)
    }

    // MARK: Card order (cards.test.ts)

    @Test func cardsShowByProviderThenAccountWhateverOrderTheyArriveIn() throws {
        let codex = report("codex", "Codex", windows: try weekly())
        let claudeWork = report("claude", "Claude", account: "work", windows: try weekly())
        let claudePersonal = report("claude", "Claude", account: "personal", windows: try weekly())
        let copilot = report("copilot", "Copilot", windows: try weekly())
        let expected = ["claude:personal", "claude:work", "codex:default", "copilot:default"]

        #expect(
            Self.ids(
                UsagePreferences.defaults.arranged(
                    [codex, claudeWork, copilot, claudePersonal])) == expected)
        #expect(
            Self.ids(
                UsagePreferences.defaults.arranged(
                    [copilot, claudePersonal, codex, claudeWork])) == expected)
    }

    @Test func cardsTheUserArrangedComeFirstInTheirOrder() throws {
        var preferences = UsagePreferences.defaults
        preferences.cardOrder = ["copilot:default", "claude:work"]
        let codex = report("codex", "Codex", windows: try weekly())
        let claudeWork = report("claude", "Claude", account: "work", windows: try weekly())
        let claudePersonal = report("claude", "Claude", account: "personal", windows: try weekly())
        let copilot = report("copilot", "Copilot", windows: try weekly())

        #expect(
            Self.ids(
                preferences.arranged([claudeWork, codex, claudePersonal, copilot]))
                == ["copilot:default", "claude:work", "claude:personal", "codex:default"])
    }

    @Test func aReportFromANewLoginLandsInItsDefaultSlotAfterTheArrangedCards() throws {
        var preferences = UsagePreferences.defaults
        preferences.arrangeCards(
            moved: "codex:default", after: ["codex:default", "claude:work"])
        let newLogin = report("claude", "Claude", account: "agent", windows: try weekly())
        let claudeWork = report("claude", "Claude", account: "work", windows: try weekly())
        let codex = report("codex", "Codex", windows: try weekly())

        #expect(
            Self.ids(preferences.arranged([newLogin, claudeWork, codex]))
                == ["codex:default", "claude:work", "claude:agent"])
    }

    @Test func anotherHostsArrangementSurvivesADropOnThisHost() throws {
        // Host A shows Codex, Claude and Gemini; host B shows Copilot and the same Claude account.
        let codex = report("codex", "Codex", windows: try weekly())
        let claudeWork = report("claude", "Claude", account: "work", windows: try weekly())
        let gemini = report("gemini", "Gemini", windows: try weekly())
        let copilot = report("copilot", "Copilot", windows: try weekly())

        var arrangedOnA = UsagePreferences.defaults
        arrangedOnA.arrangeCards(
            moved: "codex:default",
            after: ["codex:default", "claude:work", "gemini:default"])
        var arrangedOnB = arrangedOnA
        arrangedOnB.arrangeCards(
            moved: "copilot:default", after: ["copilot:default", "claude:work"])

        #expect(
            Self.ids(arrangedOnB.arranged([codex, claudeWork, gemini]))
                == ["codex:default", "claude:work", "gemini:default"])
        #expect(
            Self.ids(arrangedOnB.arranged([claudeWork, copilot]))
                == ["copilot:default", "claude:work"])
    }

    @Test func aSwapMovesOnlyTheDraggedCard() throws {
        // Gemini sits between Codex and Copilot, but only another host shows it.
        var preferences = UsagePreferences.defaults
        preferences.cardOrder = ["codex:default", "gemini:default", "copilot:default"]
        preferences.arrangeCards(
            moved: "codex:default", after: ["copilot:default", "codex:default"])
        let codex = report("codex", "Codex", windows: try weekly())
        let copilot = report("copilot", "Copilot", windows: try weekly())
        let gemini = report("gemini", "Gemini", windows: try weekly())

        #expect(
            Self.ids(preferences.arranged([codex, copilot]))
                == ["copilot:default", "codex:default"])
        #expect(
            Self.ids(preferences.arranged([gemini, copilot]))
                == ["gemini:default", "copilot:default"])
    }

    // MARK: Cards turned off (cards.test.ts)

    @Test func aCardTurnsOffAndBackOn() {
        let codex = report("codex", "Codex")
        var preferences = UsagePreferences.defaults
        preferences.setCardOn("codex:default", on: false)
        #expect(preferences.cardVisibility == ["codex:default": false])
        #expect(preferences.isCardOn(codex) == false)

        preferences.setCardOn("codex:default", on: true)
        #expect(preferences.cardVisibility == ["codex:default": true])
        #expect(preferences.isCardOn(codex))
    }

    @Test func sourcesHintedOffByDefaultStayHiddenUntilTurnedOn() throws {
        let codex = report("codex", "Codex", windows: try weekly())
        let uninstalled = report(
            "copilot", "GitHub Copilot", defaultEnabled: false, windows: try weekly())

        #expect(UsagePreferences.defaults.isCardOn(uninstalled) == false)
        #expect(
            Self.ids(UsagePreferences.defaults.reportsOn([codex, uninstalled]))
                == ["codex:default"])

        var optedIn = UsagePreferences.defaults
        optedIn.setCardOn(uninstalled.id, on: true)
        #expect(optedIn.isCardOn(uninstalled))
        #expect(
            Self.ids(optedIn.reportsOn([codex, uninstalled]))
                == ["codex:default", "copilot:default"])
    }

    @Test func aTurnedOffAccountLeavesTheSidebarSummary() throws {
        var preferences = UsagePreferences.defaults
        preferences.setCardOn("codex:default", on: false)
        let codex = report("codex", "Codex", windows: try weekly())
        let claudeWork = report("claude", "Claude", account: "work", windows: try weekly())

        #expect(
            Self.ids(preferences.reportsOn([codex, claudeWork])) == ["claude:work"])
    }

    @Test func theSidebarSummaryFollowsTheCardOrder() throws {
        var preferences = UsagePreferences.defaults
        preferences.cardOrder = ["codex:default"]
        let claudeWork = report("claude", "Claude", account: "work", windows: try weekly())
        let codex = report("codex", "Codex", windows: try weekly())

        #expect(
            Self.ids(preferences.reportsOn([claudeWork, codex]))
                == ["codex:default", "claude:work"])
    }

    // MARK: Pinned windows (preferences.test.ts, pinned.test.ts)

    @Test func defaultSummaryWindowsArePinnedAndOneToggleRemovesOnlyThatRow() throws {
        let claude = report(
            "claude", "Claude",
            windows: [
                try window("five_hour", "5-hour", summary: true, usedPct: 31),
                try window("weekly", "Weekly", summary: true, usedPct: 54),
            ])
        let codex = report(
            "codex", "Codex",
            windows: [try window("five_hour", "5-hour", summary: true, usedPct: 7)])
        let reports = [claude, codex]
        let pins = [
            UsagePin(sourceId: "claude", windowId: "five_hour"),
            UsagePin(sourceId: "claude", windowId: "weekly"),
            UsagePin(sourceId: "codex", windowId: "five_hour"),
        ]

        for pin in pins {
            #expect(UsagePreferences.defaults.isPinned(pin, reports: reports))
        }

        var changed = UsagePreferences.defaults
        changed.togglePin(pins[1], reports: reports)
        #expect(changed.isPinned(pins[1], reports: reports) == false)
        #expect(changed.isPinned(pins[0], reports: reports))
        #expect(changed.isPinned(pins[2], reports: reports))

        changed.togglePin(pins[0], reports: reports)
        changed.togglePin(pins[2], reports: reports)
        // An explicit empty selection is a choice, not "follow the defaults".
        let restored = try JSONDecoder().decode(
            UsagePreferences.self, from: JSONEncoder().encode(changed))
        for pin in pins {
            #expect(restored.isPinned(pin, reports: reports) == false)
        }
    }

    @Test func pinsStayInTheOrderTheUserPinnedThem() {
        var preferences = UsagePreferences.defaults
        let codexWeekly = UsagePin(sourceId: "codex", windowId: "weekly")
        let claudeFiveHour = UsagePin(sourceId: "claude", windowId: "five-hour")
        preferences.togglePin(codexWeekly, reports: [])
        preferences.togglePin(claudeFiveHour, reports: [])

        #expect(preferences.pins == [codexWeekly, claudeFiveHour])
        #expect(preferences.isPinned(codexWeekly, reports: []))
        #expect(
            preferences.isPinned(
                UsagePin(sourceId: "claude", windowId: "weekly"), reports: []) == false)
    }

    @Test func unpinningKeepsTheOtherPinsInOrder() {
        let codexWeekly = UsagePin(sourceId: "codex", windowId: "weekly")
        let claudeFiveHour = UsagePin(sourceId: "claude", windowId: "five-hour")
        let claudeWeekly = UsagePin(sourceId: "claude", windowId: "weekly")
        var preferences = UsagePreferences.defaults
        preferences.pins = [codexWeekly, claudeFiveHour, claudeWeekly]

        preferences.togglePin(claudeFiveHour, reports: [])

        #expect(preferences.pins == [codexWeekly, claudeWeekly])
    }

    // MARK: Stored preferences (cards.test.ts, preferences.test.ts)

    @Test func everyChoiceSurvivesASaveAndReload() throws {
        var saved = UsagePreferences.defaults
        saved.displayAs = .remaining
        saved.cardOrder = ["codex:default"]
        saved.setCardOn("claude:work", on: false)
        saved.pins = [UsagePin(sourceId: "codex", windowId: "weekly")]

        let restored = try JSONDecoder().decode(
            UsagePreferences.self, from: JSONEncoder().encode(saved))

        #expect(restored == saved)
    }

    @Test func malformedOrMissingFieldsReadAsTheirDefaults() throws {
        let data = Data(
            #"{"displayAs":"sideways","cardOrder":"bad","cardVisibility":[1]}"#.utf8)
        let decoded = try JSONDecoder().decode(UsagePreferences.self, from: data)

        #expect(decoded == UsagePreferences.defaults)
    }

    @Test func missingOrBadPinsReadAsNilWhileAnExplicitEmptySelectionStaysEmpty() throws {
        let cases: [(json: String, pins: [UsagePin]?)] = [
            (#"{"pins":[]}"#, []),
            (#"{"pins":null}"#, nil),
            (#"{"pins":"bad"}"#, nil),
            (#"{}"#, nil),
        ]
        for testCase in cases {
            let decoded = try JSONDecoder().decode(
                UsagePreferences.self, from: Data(testCase.json.utf8))
            #expect(decoded.pins == testCase.pins)
        }
    }
}
