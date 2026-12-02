#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// One model row, plus its profile action. The action is a sibling of the row's own button rather
/// than a button inside it, matching upstream's "separate buttons" rule (`ModelRow` in
/// `model-browser.tsx`). On iOS there is no hover, so it is always visible like upstream's native
/// compact picker.
struct ModelPickerModelRow: View {
    let model: AgentModelDefinition
    let selected: Bool
    /// Whether this row sits inside the "Older models" fold. A legacy model in a flat list (an
    /// all-previous-release catalogue) has nothing to be older than, so it carries no tag.
    let folded: Bool
    /// Profiles that already name this model, in stored order.
    let profiled: [AgentProfile]
    let catalog: AgentControlStore?
    let onPick: () -> Void
    let onCreateProfile: ((AgentProfileSeed) -> Void)?
    let onEditProfile: ((AgentProfile) -> Void)?
    let onEditProfiles: (() -> Void)?

    var body: some View {
        HStack(spacing: 0) {
            ListRow(title: model.label, subtitle: model.description, accessory: accessory) {
                onPick()
            }
            profileAction
        }
    }

    /// A row inside the fold carries the "Older" tag. The fold membership, not the model's flag
    /// alone, decides: the tag and its test share this one definition.
    static func isOlder(_ model: AgentModelDefinition, folded: Bool) -> Bool {
        folded && model.legacy == true && model.isDefault != true
    }

    private var accessory: ListRow.Accessory {
        // A folded previous release carries the "Older" tag; the check wins a slot beside it when
        // it is the current model.
        if Self.isOlder(model, folded: folded) {
            return .checkmarkAndBadge(selected, "Older")
        }
        if selected { return .checkmark(true) }
        return model.isDefault == true ? .badge("Default") : .none
    }

    @ViewBuilder private var profileAction: some View {
        if profiled.isEmpty {
            if let onCreateProfile {
                actionButton(
                    label: "Create profile from \(model.label)",
                    identifier: "model.createProfile.\(model.provider).\(model.id)"
                ) {
                    onCreateProfile(
                        AgentProfileSeed(
                            provider: model.provider, modelId: model.id, name: model.label))
                } content: {
                    Image(systemName: "plus")
                        .font(.glyph(.small, weight: .light))
                        .foregroundStyle(Palette.secondaryInk)
                }
            }
        } else if profiled.count == 1, let profile = profiled.first, let onEditProfile {
            actionButton(
                label: "Edit profile \(profile.name)",
                identifier: "model.editProfile.\(profile.id)"
            ) {
                onEditProfile(profile)
            } content: {
                ProfileGlyph(icon: profile.icon, provider: profile.provider, catalog: catalog)
            }
        } else if let onEditProfiles {
            let first = profiled[0]
            actionButton(
                label: "Edit profiles for \(model.label)",
                identifier: "model.editProfiles.\(model.provider).\(model.id)"
            ) {
                onEditProfiles()
            } content: {
                ProfileGlyph(icon: first.icon, provider: first.provider, catalog: catalog)
            }
        }
    }

    private func actionButton<Label: View>(
        label: String,
        identifier: String,
        action: @escaping () -> Void,
        @ViewBuilder content: () -> Label
    ) -> some View {
        Button(action: action) {
            content()
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
        .padding(.trailing, Space.sm)
    }
}
#endif
