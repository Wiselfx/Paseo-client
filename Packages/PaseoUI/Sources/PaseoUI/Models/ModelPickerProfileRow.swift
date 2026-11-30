#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One saved profile in the model picker. The row is an action, not a selection: applying a
/// profile writes its values into the composer and nothing stays bound to it, so there is no
/// checkmark. Mirrors upstream's `AgentProfilePickerRowView`.
struct ModelPickerProfileRow: View {
    let profile: AgentProfile
    let catalog: AgentControlStore?
    let onApply: () -> Void

    var body: some View {
        let summary = AgentProfileSummary.line(profile, catalog: catalog)
        Button(action: onApply) {
            HStack(spacing: Space.md) {
                ProfileGlyph(icon: profile.icon, provider: profile.provider, catalog: catalog)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.name)
                        .font(.paseo(.body))
                        .foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    Text(summary)
                        .font(.paseo(.footnote))
                        .foregroundStyle(Palette.secondaryInk)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, Space.lg)
            .padding(.vertical, Space.md)
            .frame(minHeight: 52)
            .contentShape(.rect)
        }
        .buttonStyle(.paseoRow)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(profile.name), \(summary)")
        .accessibilityHint("Apply profile")
        .accessibilityIdentifier("model.profile.\(profile.id)")
    }
}
#endif
