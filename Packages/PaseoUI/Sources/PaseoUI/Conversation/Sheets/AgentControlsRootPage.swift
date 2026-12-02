#if canImport(UIKit)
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

    var body: some View {
        VStack(spacing: Space.md) {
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
