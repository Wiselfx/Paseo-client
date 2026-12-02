import PaseoProtocol
import Testing

@testable import PaseoUI

/// The provider switch marker and staging copy (upstream 5f453a2f74 `en.ts`
/// `message.providerSwitch.*` and `composer.providerSwitch.*`). These are the exact strings the
/// transcript and composer render.
@Suite struct ProviderSwitchViewTests {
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
}
