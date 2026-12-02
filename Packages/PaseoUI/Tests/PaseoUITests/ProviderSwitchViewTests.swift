import PaseoProtocol
import PaseoStore
import Testing

@testable import PaseoUI

/// The provider switch marker and staging copy (upstream 5f453a2f74 `en.ts`
/// `message.providerSwitch.*` and `composer.providerSwitch.*`). These are the exact strings the
/// transcript and composer render.
@Suite @MainActor
struct ProviderSwitchViewTests {
    private func context(
        truncated: Bool = false, reasons: [String]? = nil
    ) -> TimelineItem.ProviderSwitch.Context {
        TimelineItem.ProviderSwitch.Context(
            includedItems: 12, truncated: truncated, charCount: 3400, budgetChars: 8000,
            omittedReasons: reasons)
    }

    @Test func titleNamesBothProviders() {
        #expect(
            ProviderSwitchMarker.title(from: "claude", to: "codex")
                == "Switched from Claude to Codex")
        #expect(ProviderSwitchMarker.displayName("opencode") == "OpenCode")
        #expect(ProviderSwitchMarker.displayName("newprovider") == "Newprovider")
    }

    @Test func expandedLinesMatchTheUpstreamCopy() {
        let marker = TimelineItem.ProviderSwitch(
            fromProvider: "claude", toProvider: "codex",
            fromModel: "claude-opus-4", toModel: "gpt-5", context: context())
        #expect(
            ProviderSwitchMarker.endpointLine(marker)
                == "Claude (claude-opus-4) -> Codex (gpt-5)")
        #expect(
            ProviderSwitchMarker.contextLine(context())
                == "\(PaseoFormat.integer(12)) items transferred "
                + "(\(PaseoFormat.integer(3400)) / \(PaseoFormat.integer(8000)) chars)")
        #expect(ProviderSwitchMarker.trimmedLine(context()) == nil)
    }

    @Test func trimmedLineMapsOmittedReasons() {
        let trimmed = context(
            truncated: true, reasons: ["tail_window_limit", "char_budget"])
        #expect(
            ProviderSwitchMarker.trimmedLine(trimmed)
                == "Trimmed: older history beyond window, character budget")
        #expect(ProviderSwitchMarker.reasonLabel("tail_window_limit") == "older history beyond window")
        #expect(ProviderSwitchMarker.reasonLabel("char_budget") == "character budget")
        // A newer reason is shown verbatim instead of being dropped.
        #expect(
            ProviderSwitchMarker.trimmedLine(context(truncated: true, reasons: ["future_reason"]))
                == "Trimmed: future_reason")
        // Truncated with no reason names nothing.
        #expect(ProviderSwitchMarker.trimmedLine(context(truncated: true)) == nil)
    }

    @Test func stagingCopyIsVerbatim() {
        #expect(
            ProviderSwitchStaging.label(providerLabel: "Codex", isRunning: false)
                == "Switching to Codex on next message")
        #expect(
            ProviderSwitchStaging.label(providerLabel: "Codex", isRunning: true)
                == "Will switch to Codex after this turn")
    }

    /// The daemon sends the marker with no turn id, so it opens a turn of its own. That turn must
    /// draw the marker (it stays visible through the fold filter) without a "Worked for 0s" header.
    @Test func aMarkerOnlyTurnDrawsNoWorkHeader() {
        let row = TimelineRow(
            id: "seq:3", turnId: nil,
            item: .providerSwitch(
                TimelineItem.ProviderSwitch(
                    fromProvider: "claude", toProvider: "codex",
                    fromModel: "claude-opus-4", toModel: "gpt-5", context: nil)),
            timestamp: "2026-12-01T00:00:10.000Z", seqStart: 3, seqEnd: 3)
        let turns = TurnBuilder.turns(from: [row], activeTurnId: nil)
        let turn = turns[0]
        let view = ClaudeTurnView(turn: turn, onMarkdown: { _ in })

        #expect(turn.userMessage == nil)
        #expect(!view.hasWork)
        #expect(!view.showsHeader)
        #expect(view.shownSegments.count == 1, "the marker stays visible in a collapsed turn")
    }
}
