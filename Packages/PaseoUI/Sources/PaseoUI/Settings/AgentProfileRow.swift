#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// The profile icon registry. A profile stores a stable key, not a glyph, so every client draws
/// the same icon and an unknown key falls back to the provider mark instead of the raw string.
/// Source: `packages/app/src/agent-profiles/internal/profile-appearance.ts`.
struct ProfileIcon: Identifiable, Hashable {
    let key: String
    let symbol: String
    let label: String

    var id: String { key }

    /// Order groups related icons, the way the upstream five-across grid does.
    static let all: [ProfileIcon] = [
        ProfileIcon(key: "code", symbol: "chevron.left.forwardslash.chevron.right", label: "Code"),
        ProfileIcon(key: "terminal", symbol: "terminal", label: "Terminal"),
        ProfileIcon(key: "bug", symbol: "ant", label: "Bug"),
        ProfileIcon(key: "wrench", symbol: "wrench.and.screwdriver", label: "Wrench"),
        ProfileIcon(key: "hammer", symbol: "hammer", label: "Hammer"),

        ProfileIcon(key: "flask", symbol: "flask", label: "Flask"),
        ProfileIcon(key: "testTube", symbol: "testtube.2", label: "Test tube"),
        ProfileIcon(key: "microscope", symbol: "microscope", label: "Microscope"),
        ProfileIcon(key: "search", symbol: "magnifyingglass", label: "Search"),
        ProfileIcon(key: "eye", symbol: "eye", label: "Eye"),

        ProfileIcon(key: "palette", symbol: "paintpalette", label: "Palette"),
        ProfileIcon(key: "feather", symbol: "feather", label: "Feather"),
        ProfileIcon(key: "pencil", symbol: "pencil", label: "Pencil"),
        ProfileIcon(key: "fileText", symbol: "doc.text", label: "Text file"),
        ProfileIcon(key: "book", symbol: "book", label: "Book"),

        ProfileIcon(key: "rocket", symbol: "rocket", label: "Rocket"),
        ProfileIcon(key: "package", symbol: "shippingbox", label: "Package"),
        ProfileIcon(key: "boxes", symbol: "square.stack.3d.up", label: "Boxes"),
        ProfileIcon(key: "server", symbol: "server.rack", label: "Server"),
        ProfileIcon(key: "database", symbol: "cylinder", label: "Database"),

        ProfileIcon(key: "cpu", symbol: "cpu", label: "CPU"),
        ProfileIcon(key: "cloud", symbol: "cloud", label: "Cloud"),
        ProfileIcon(key: "globe", symbol: "globe", label: "Globe"),
        ProfileIcon(key: "gitBranch", symbol: "arrow.triangle.branch", label: "Git branch"),
        ProfileIcon(key: "layers", symbol: "square.3.layers.3d", label: "Layers"),

        ProfileIcon(key: "compass", symbol: "location.north.circle", label: "Compass"),
        ProfileIcon(key: "brain", symbol: "brain.head.profile", label: "Brain"),
        ProfileIcon(key: "sparkles", symbol: "sparkles", label: "Sparkles"),
        ProfileIcon(key: "shield", symbol: "shield", label: "Shield"),
    ]

    /// Nil for an unchanged or unknown key, so both draw the default.
    static func resolve(_ key: String?) -> ProfileIcon? {
        guard let key, !key.isEmpty else { return nil }
        return all.first { $0.key == key }
    }
}

/// How a profile is drawn everywhere it appears: the chosen icon, else the provider's mark, else
/// a plain star. Mirrors upstream's `AgentProfileGlyph` fallback chain.
struct ProfileGlyph: View {
    let icon: String?
    let provider: String?
    let catalog: AgentControlStore?

    var body: some View {
        Group {
            if let resolved = ProfileIcon.resolve(icon) {
                Image(systemName: resolved.symbol)
                    .font(.glyph(.regular))
            } else if let provider, !provider.isEmpty {
                if let entry = catalog?.provider(provider) {
                    ProviderGlyph(label: entry.label ?? provider, iconSvg: entry.iconSvg)
                } else {
                    Text(monogram(provider))
                        .font(.paseo(.caption2, weight: .semibold))
                }
            } else {
                Image(systemName: "star")
                    .font(.glyph(.regular))
            }
        }
        .foregroundStyle(Palette.secondaryInk)
        .frame(width: 30, height: 30)
        .background(Palette.chip, in: .rect(cornerRadius: Radius.sm, style: .continuous))
        .accessibilityHidden(true)
    }

    /// "Claude" → "Cl", "openai/codex" → "Co", like `ProviderGlyph`.
    private func monogram(_ provider: String) -> String {
        let letters = provider.trimmingCharacters(in: .whitespacesAndNewlines)
            .drop { !$0.isLetter }
        guard let first = letters.first else { return "?" }
        return String(first).uppercased() + String(letters.dropFirst().prefix(1)).lowercased()
    }
}

/// The one-line résumé and the labels a search matches, resolved from the catalogue. Every label
/// falls back to the stored id, so a row stays readable while the provider catalogue is offline,
/// or when the daemon no longer ships the model the profile names.
/// Source: `packages/app/src/agent-profiles/internal/profile-summary.ts`.
@MainActor
enum AgentProfileSummary {
    /// The profile's provider switches, whether it stores them in the current `options` field or
    /// the older `featureValues` one.
    static func options(_ profile: AgentProfile) -> [String: JSONValue] {
        profile.options ?? profile.featureValues ?? [:]
    }

    static func featureCount(_ profile: AgentProfile) -> Int {
        options(profile).count
    }

    /// Provider, model, mode, thinking, feature count and system-prompt markers, in upstream's
    /// order. Note text is shown on its own line, not in this list.
    static func tags(_ profile: AgentProfile, catalog: AgentControlStore?) -> [String] {
        var tags: [String] = []
        let providerLabel =
            catalog?.provider(profile.provider)?.label ?? profile.provider
        tags.append(providerLabel)
        if let model = profile.model, !model.isEmpty {
            tags.append(catalog?.models(forProvider: profile.provider).first { $0.id == model }?.label ?? model)
        }
        if let modeId = profile.modeId, !modeId.isEmpty {
            tags.append(catalog?.modes(forProvider: profile.provider).first { $0.id == modeId }?.label ?? modeId)
        }
        if let thinkingId = profile.thinkingOptionId, !thinkingId.isEmpty {
            let effectiveModel =
                profile.model ?? catalog?.defaultModel(forProvider: profile.provider)?.id
            let options = effectiveModel.map {
                catalog?.thinkingOptions(forProvider: profile.provider, modelId: $0) ?? []
            } ?? []
            tags.append(options.first { $0.id == thinkingId }?.label ?? thinkingId)
        }
        let count = featureCount(profile)
        if count > 0 {
            tags.append(count == 1 ? "1 feature" : "\(count) features")
        }
        if let systemPrompt = profile.systemPrompt,
            !systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            tags.append("System prompt")
        }
        return tags
    }

    static func line(_ profile: AgentProfile, catalog: AgentControlStore?) -> String {
        tags(profile, catalog: catalog).joined(separator: " · ")
    }
}

/// One saved agent profile: its icon, name, a provider/model/mode/thinking summary, optional
/// notes, and a menu with edit, duplicate, reorder and remove. The summary is resolved here from
/// the catalogue, so only a row whose inputs changed re-runs those lookups.
struct AgentProfileRow: View {
    let profile: AgentProfile
    let catalog: AgentControlStore
    let isFirst: Bool
    let isLast: Bool
    /// False while search results are filtered: order is not the stored order, so moving is off.
    let canReorder: Bool
    let onEdit: () -> Void
    let onDuplicate: () -> Void
    let onMove: (Int) -> Void
    let onMoveToTop: () -> Void
    let onDelete: () -> Void

    var body: some View {
        let summary = AgentProfileSummary.line(profile, catalog: catalog)
        HStack(alignment: .top, spacing: Space.md) {
            Button(action: onEdit) {
                HStack(alignment: .top, spacing: Space.md) {
                    ProfileGlyph(
                        icon: profile.icon, provider: profile.provider, catalog: catalog)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(profile.name)
                            .font(.paseo(.body))
                            .lineLimit(1)
                            .accessibilityIdentifier("settings.profiles.name.\(profile.id)")
                        Text(summary)
                            .font(.paseo(.codeCaption))
                            .foregroundStyle(Palette.secondaryInk)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let notes = profile.notes, !notes.isEmpty {
                            Text(notes)
                                .font(.paseo(.footnote))
                                .foregroundStyle(Palette.secondaryInk)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(profile.name), \(summary)")
            .accessibilityHint("Edit profile")

            actions
        }
        .padding(.horizontal, Space.lg)
        .padding(.vertical, 9)
        .frame(minHeight: 56)
    }

    private var actions: some View {
        Menu {
            Button {
                onEdit()
            } label: {
                Label("Edit profile", systemImage: "pencil")
            }
            .accessibilityIdentifier("settings.profiles.edit.\(profile.id)")

            Button {
                onDuplicate()
            } label: {
                Label("Duplicate", systemImage: "plus.square.on.square")
            }
            .accessibilityIdentifier("settings.profiles.duplicate.\(profile.id)")

            if canReorder, !isFirst || !isLast {
                Divider()
                if !isFirst {
                    Button {
                        Haptics.light()
                        onMove(-1)
                    } label: {
                        Label("Move up", systemImage: "arrow.up")
                    }
                    .accessibilityIdentifier("settings.profiles.move.up.\(profile.id)")
                }
                if !isLast {
                    Button {
                        Haptics.light()
                        onMove(1)
                    } label: {
                        Label("Move down", systemImage: "arrow.down")
                    }
                    .accessibilityIdentifier("settings.profiles.move.down.\(profile.id)")
                }
                if !isFirst {
                    Button {
                        Haptics.light()
                        onMoveToTop()
                    } label: {
                        Label("Move to top", systemImage: "arrow.up.to.line")
                    }
                    .accessibilityIdentifier("settings.profiles.move.top.\(profile.id)")
                }
            }

            Divider()

            Button(role: .destructive) {
                onDelete()
            } label: {
                Label("Remove", systemImage: "trash")
            }
            .accessibilityIdentifier("settings.profiles.delete.\(profile.id)")
        } label: {
            Image(systemName: "ellipsis")
                .font(.glyph(.regular, weight: .regular))
                .foregroundStyle(Palette.tertiaryInk)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel("Actions for \(profile.name)")
        .accessibilityIdentifier("settings.profiles.menu.\(profile.id)")
    }
}
#endif
