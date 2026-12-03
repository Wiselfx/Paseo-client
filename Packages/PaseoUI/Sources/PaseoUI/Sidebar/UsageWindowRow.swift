#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One window of an account's usage card: upstream's label, the share the preference shows,
/// upstream's countdown and exact reset time, and, while the sidebar summary is on, a pin glyph.
///
/// The whole row is the pin control while the summary is on, so VoiceOver reads what pinning
/// does, not a bare pin image (`packages/app/src/usage/window-bar.tsx:30-124`).
struct UsageWindowRow: View {
    let window: ProviderUsageWindow
    /// What pinning this row names: "Pin Claude (work) Session".
    let pinLabel: String
    let displayAs: UsageDisplayAs
    let retained: Bool
    let pinned: Bool
    /// Whether the row pins at all. Only while the sidebar summary is shown.
    let pinnable: Bool
    let now: Date
    let onTogglePin: () -> Void

    var body: some View {
        let display = UsageModel.display(
            window, as: displayAs, retained: retained, now: now)
        let reset = [display.countdown, display.exactTime].compactMap { $0 }
            .joined(separator: " · ")
        let content = UsageWindowRowContent(
            display: display,
            reset: reset,
            pinned: pinned,
            showsPin: pinnable)
        if pinnable {
            Button(action: onTogglePin) {
                content
            }
            .buttonStyle(.paseoRow)
            .accessibilityLabel(
                UsageModel.windowRowLabel(
                    pinLabel: pinLabel,
                    value: display.value,
                    trailing: reset.isEmpty ? nil : reset))
            // The row is a toggle (Upstream: `window-bar.tsx:82-84` `accessibilityRole="checkbox"`
            // plus `checked`); the value states the checked state in words VoiceOver reads.
            .accessibilityAddTraits(.isToggle)
            .accessibilityValue(pinned ? "Pinned" : "Not pinned")
        } else {
            content
        }
    }
}

#endif
