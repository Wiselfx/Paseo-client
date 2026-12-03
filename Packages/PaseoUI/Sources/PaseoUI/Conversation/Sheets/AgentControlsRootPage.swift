#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The agent-controls sheet's first page: one row per control, each showing its current value
/// and opening that page. The Provider row (and Features row) only appears when the daemon and
/// the agent offer it.
struct AgentControlsRootPage: View {
    let providerDetail: String?
    let providerValue: String
    /// `features.providerSwitching`; false on a 0.17.4 host, which keeps the old four rows.
    let showsProvider: Bool
    let modelValue: String
    let thinkingValue: String
    let modeValue: String
    /// Nil when the agent offers no features: the row is not shown.
    let featuresSummary: String?
    let onSelect: (ClaudeAgentControlsSheet.Page) -> Void
    /// Profiles this running agent can apply, already filtered to its provider.
    var profiles: [AgentProfile] = []
    var catalog: AgentControlStore? = nil
    /// `features.agentProfiles`: a host without it stores no profiles, so the card is hidden.
    var profilesFeatureOn = false
    /// The sheet owns this so page navigation does not fold the card; a reopening sheet starts
    /// collapsed for a running agent.
    @Binding var profilesExpanded: Bool
    var onApplyProfile: ((AgentProfile) -> Void)? = nil
    var onEditProfiles: (() -> Void)? = nil

    private var profilesPresentation: (visible: Bool, initiallyExpanded: Bool) {
        AgentProfilesCard.presentation(
            isDraft: false, hasProfiles: !profiles.isEmpty, featureOn: profilesFeatureOn)
    }

    var body: some View {
        VStack(spacing: Space.md) {
            // Upstream's topStack: Profiles above the Model card, with the same gap.
            if profilesPresentation.visible {
                AgentProfilesCard(
                    profiles: profiles, catalog: catalog, expanded: $profilesExpanded,
                    onApply: { onApplyProfile?($0) }, onEditProfiles: onEditProfiles)
            }
            RowGroup {
                if showsProvider {
                    ListRow(
                        title: "Provider", subtitle: providerDetail,
                        accessory: .value(providerValue)
                    ) { onSelect(.providers) }
                    RowDivider()
                }
                ListRow(title: "Model", accessory: .value(modelValue)) { onSelect(.models) }
                RowDivider()
                ListRow(title: "Thinking", accessory: .value(thinkingValue)) { onSelect(.thinking) }
                RowDivider()
                ListRow(title: "Mode", accessory: .value(modeValue)) { onSelect(.modes) }
                if let featuresSummary {
                    RowDivider()
                    ListRow(title: "Features", accessory: .value(featuresSummary)) {
                        onSelect(.features)
                    }
                }
            }
            .padding(.horizontal, Space.lg)
        }
    }
}
#endif
