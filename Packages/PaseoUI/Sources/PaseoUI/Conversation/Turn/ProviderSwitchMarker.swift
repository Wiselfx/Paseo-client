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

    @State private var expanded: Bool

    /// `initiallyExpanded` exists for the simulator harness, which measures both layouts; the
    /// transcript always starts collapsed.
    init(item: TimelineItem.ProviderSwitch, initiallyExpanded: Bool = false) {
        self.item = item
        _expanded = State(initialValue: initiallyExpanded)
    }

    private var hasContext: Bool { item.context != nil }

    var body: some View {
        VStack(spacing: Space.sm) {
            HStack(spacing: Space.sm) {
                ClaudeDivider()
                trigger
                ClaudeDivider()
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

    @ViewBuilder private var trigger: some View {
        let label = HStack(spacing: Space.xs) {
            Image(systemName: "arrow.left.arrow.right")
                .font(.glyph(.small, weight: .regular))
                .accessibilityHidden(true)
            Text(Self.title(from: item.fromProvider, to: item.toProvider))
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

        if hasContext {
            Button {
                expanded.toggle()
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Self.title(from: item.fromProvider, to: item.toProvider))
            .accessibilityHint(expanded ? "Collapses the switch details" : "Shows what the switch carried over")
            .accessibilityAddTraits(.isButton)
        } else {
            label
                .accessibilityElement(children: .combine)
                .accessibilityLabel(Self.title(from: item.fromProvider, to: item.toProvider))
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

    /// Provider ids are open strings. The catalogue's label is not available inside a timeline
    /// row, so known ids get their product spelling and anything newer is capitalised.
    nonisolated static func displayName(_ provider: String) -> String {
        switch provider {
        case "claude": "Claude"
        case "codex": "Codex"
        case "opencode": "OpenCode"
        case "pi": "Pi"
        case "omp": "OMP"
        case "gemini": "Gemini"
        case "cursor": "Cursor"
        case "copilot": "Copilot"
        default: provider.prefix(1).uppercased() + provider.dropFirst()
        }
    }
}
#endif
