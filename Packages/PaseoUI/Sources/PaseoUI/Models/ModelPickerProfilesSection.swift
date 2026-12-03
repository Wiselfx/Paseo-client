#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The model picker's Profiles section: the saved profiles offered above the provider's models,
/// with a link into the roster. Upstream pins the same section above the list on a single-provider
/// picker (`AgentProfilesPickerSection` in `model-browser.tsx`).
struct ModelPickerProfilesSection: View {
    let profiles: [AgentProfile]
    let catalog: AgentControlStore?
    /// False renders the rows without a heading, for the compact search results.
    var showsHeading = true
    let onApply: (AgentProfile) -> Void
    let onEditProfiles: (() -> Void)?

    var body: some View {
        VStack(spacing: Space.sm) {
            if showsHeading {
                HStack(spacing: Space.sm) {
                    Text("Profiles")
                        .font(.paseo(.callout))
                        .foregroundStyle(Palette.secondaryInk)
                    Spacer(minLength: 0)
                    if let onEditProfiles {
                        Button("Edit", action: onEditProfiles)
                            .font(.paseo(.callout))
                            .foregroundStyle(Palette.accentInk)
                            .buttonStyle(.paseoPress)
                            // A 44 pt hit square that does not grow the header row.
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(.rect)
                            .padding(.vertical, -Space.md)
                            .accessibilityLabel("Edit agent profiles")
                            .accessibilityIdentifier("model.profiles.edit")
                    }
                }
                .padding(.horizontal, Space.lg)
            }
            RowGroup {
                ForEach(profiles.enumerated(), id: \.element.id) { index, profile in
                    ModelPickerProfileRow(profile: profile, catalog: catalog) {
                        onApply(profile)
                    }
                    if index < profiles.count - 1 { RowDivider() }
                }
            }
            .padding(.horizontal, Space.lg)
        }
    }
}
#endif
