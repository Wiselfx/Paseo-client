import Testing
@testable import PaseoUI

// Matches upstream's `formatDuration` and `getTurnDurationLabel` (`utils/time.ts`,
// `assistant-turn-footer-label.ts`).
@Test func durationTextMatchesUpstreamFormatting() {
    #expect(DurationText.workedFor(14) == "Worked for 14s")
    #expect(DurationText.short(59.9) == "59s")
    #expect(DurationText.short(60) == "1m")
    #expect(DurationText.short(130) == "2m 10s")
    #expect(DurationText.short(3_600) == "1h")
    #expect(DurationText.short(3_900) == "1h 5m")
}
