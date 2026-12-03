#if canImport(UIKit)
import PaseoProtocol
import SwiftUI

/// In-chat provider switch marker: a divider line reading "Switched from A to B" with a swap
/// glyph, and — when the daemon reported the context it carried over — an expandable card with
/// the endpoints, the transferred-item count and any trimming reasons.
///
/// Upstream `components/message.tsx` `ProviderSwitchMarker` + `en.ts`
/// `message.providerSwitch.*` (5f453a2f74).
struct ProviderSwitchMarker: View {
    let item: TimelineItem.ProviderSwitch

    /// View-local, so a recycled transcript cell collapses the card again. Accepted: hoisting it
    /// would mean transcript-wide state keyed by a row that usually stays collapsed.
    @State private var expanded: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// `initiallyExpanded` exists for the simulator harness, which measures both layouts; the
    /// transcript always starts collapsed.
    init(item: TimelineItem.ProviderSwitch, initiallyExpanded: Bool = false) {
        self.item = item
        _expanded = State(initialValue: initiallyExpanded)
    }

    private var hasContext: Bool { item.context != nil }

    var body: some View {
        VStack(spacing: Space.sm) {
            if hasContext {
                Button(action: toggleExpanded) {
                    // The whole row, dividers included, is the hit area; the label alone is a
                    // small target and the separators are decoration around it.
                    dividerRow.contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityHint(
                    expanded ? "Collapses the switch details" : "Shows what the switch carried over")
            } else {
                dividerRow
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(title)
            }
            if expanded, let context = item.context {
                details(context)
                    .transition(.opacity)
            }
        }
        .padding(.vertical, Space.sm)
        .padding(.horizontal, Space.xs)
        .accessibilityElement(children: .contain)
    }

    private var title: String {
        Self.title(from: item.fromProvider, to: item.toProvider)
    }

    private var dividerRow: some View {
        HStack(spacing: Space.sm) {
            ClaudeDivider()
            label
            ClaudeDivider()
        }
    }

    private var label: some View {
        HStack(spacing: Space.xs) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.glyph(.small, weight: .regular))
                .accessibilityHidden(true)
            Text(title)
                .font(.paseo(.footnote))
                .lineLimit(1)
                .truncationMode(.tail)
            if hasContext {
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.glyph(.small, weight: .regular))
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(Palette.tertiaryInk)
    }

    private func toggleExpanded() {
        // `withAnimation` gives the card's `.transition(.opacity)` a context to animate in; the
        // design system's disclosure curve is nil under Reduce Motion.
        withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
            expanded.toggle()
        }
    }

    private func details(_ context: TimelineItem.ProviderSwitch.Context) -> some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            Text(Self.endpointLine(item))
            Text(Self.contextLine(context))
            if let trimmed = Self.trimmedLine(context) {
                Text(trimmed)
            }
        }
        .font(.paseo(.caption))
        .foregroundStyle(Palette.secondaryInk)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, Space.sm)
        .padding(.horizontal, Space.md)
        .background(Palette.panel, in: .rect(cornerRadius: Radius.md))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.md).stroke(Palette.cardBorder, lineWidth: 0.5)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: Strings (upstream `en.ts` `message.providerSwitch.*`)

    nonisolated static func title(from: String, to: String) -> String {
        "Switched from \(displayName(from)) to \(displayName(to))"
    }

    nonisolated static func endpointLine(_ item: TimelineItem.ProviderSwitch) -> String {
        "\(endpoint(provider: item.fromProvider, model: item.fromModel)) -> "
            + endpoint(provider: item.toProvider, model: item.toModel)
    }

    /// Upstream resolves the model label from the host's provider catalogue; a timeline row has
    /// no catalogue here, so the endpoint line prints the raw model id. Recorded in
    /// `docs/parity/UPSTREAM.md` under the lane's known gaps.
    nonisolated static func endpoint(provider: String, model: String?) -> String {
        guard let model, !model.isEmpty else { return displayName(provider) }
        return "\(displayName(provider)) (\(model))"
    }

    nonisolated static func contextLine(_ context: TimelineItem.ProviderSwitch.Context) -> String {
        "\(PaseoFormat.integer(context.includedItems)) items transferred "
            + "(\(PaseoFormat.integer(context.charCount)) / "
            + "\(PaseoFormat.integer(context.budgetChars)) chars)"
    }

    /// "Trimmed: older history beyond window, character budget" when the daemon says what it
    /// dropped; nil when it did not truncate or named no reason.
    nonisolated static func trimmedLine(_ context: TimelineItem.ProviderSwitch.Context) -> String? {
        guard context.truncated, let reasons = context.omittedReasons, !reasons.isEmpty else {
            return nil
        }
        let words = reasons.map(reasonLabel).joined(separator: ", ")
        return "Trimmed: \(words)"
    }

    nonisolated static func reasonLabel(_ reason: String) -> String {
        switch reason {
        case "tail_window_limit": "older history beyond window"
        case "char_budget": "character budget"
        default: reason
        }
    }

    /// Provider ids are open strings. Picker rows use the daemon catalogue's `label`; a timeline
    /// row has no catalogue in its environment, so it falls back to the shared spelling helper
    /// (known ids keep their product casing, anything newer is capitalised).
    nonisolated static func displayName(_ provider: String) -> String {
        ProviderDisplayName.name(for: provider)
    }
}
#endif
