#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Agent settings Home's Profiles card (upstream c026b27639, `CollapsibleProfilesCard`): the saved
/// profiles sit above the Model row, collapsed for a running agent and open for a new chat.
///
/// The expansion lives in the sheet so moving to another page and back does not fold it, and so a
/// reopened sheet starts from its own initial state. Rows apply a profile through the same
/// `applyProfile` path the Model page uses; "Edit profiles" opens the roster when the host can
/// store profiles.
struct AgentProfilesCard: View {
    let profiles: [AgentProfile]
    let catalog: AgentControlStore?
    @Binding var expanded: Bool
    let onApply: (AgentProfile) -> Void
    let onEditProfiles: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Whether the card is shown and how it starts: hidden without the host feature or without
    /// profiles, open for a new chat (draft) and collapsed for a running agent.
    static func presentation(
        isDraft: Bool, hasProfiles: Bool, featureOn: Bool
    ) -> (visible: Bool, initiallyExpanded: Bool) {
        let visible = featureOn && hasProfiles
        // A new chat starts open; a running agent's Home starts collapsed.
        return (visible, visible && isDraft)
    }

    var body: some View {
        VStack(spacing: Space.sm) {
            RowGroup {
                Button(action: toggle) {
                    header
                }
                .buttonStyle(.paseoRow)
                .accessibilityLabel("Profiles, \(summary)")
                .accessibilityValue(expanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("agentProfiles.card")
            }
            .padding(.horizontal, Space.lg)
            if expanded {
                ModelPickerProfilesSection(
                    profiles: profiles, catalog: catalog, showsHeading: false,
                    onApply: onApply, onEditProfiles: nil)
                if let onEditProfiles {
                    RowGroup {
                        ListRow(title: "Edit profiles", accessory: .chevron, action: onEditProfiles)
                    }
                    .padding(.horizontal, Space.lg)
                    .accessibilityIdentifier("agentProfiles.edit")
                }
            }
        }
    }

    private var header: some View {
        HStack(spacing: Space.md) {
            Text("Profiles")
                .font(.paseo(.body))
                .foregroundStyle(Palette.ink)
            Spacer(minLength: 0)
            Text(summary)
                .font(.paseo(.callout))
                .foregroundStyle(Palette.secondaryInk)
            Image(systemName: "chevron.down")
                .font(.glyph(.small, weight: .semibold))
                .foregroundStyle(Palette.tertiaryInk)
                .rotationEffect(.degrees(expanded ? 0 : -90))
                .accessibilityHidden(true)
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, Space.md)
        .frame(minHeight: 44)
        .contentShape(.rect)
    }

    private var summary: String {
        profiles.count == 1 ? "1 profile" : "\(profiles.count) profiles"
    }

    private func toggle() {
        withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
            expanded.toggle()
        }
    }
}
#endif
