#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Provider detail: the models the host probed for this provider. Read-only; the host owns the
/// catalogue. When the host advertises `providerShownModels`, each row is a checkbox: checked
/// models list first in pickers, and Reset shows them all again. Upstream:
/// `provider-settings/internal/use-shown-models.tsx` and `shown-models.ts`.
struct DiscoveredModelsSection: View {
    let session: HostSession
    let providerID: String
    let models: [AgentModelDefinition]
    /// Shown when `models` is empty: loading, the catalogue error, or "none discovered".
    let emptyText: String

    @Environment(\.toast) private var toast
    /// The list being saved. Each save sends the whole list, so the latest one wins.
    @State private var pendingShown: [String]?
    /// The order the rows were sorted in when the page opened or after a reset or undo. Checking a
    /// box must not move a row under the pointer, so this is deliberately not `shown`.
    @State private var arrangement: [String]?
    @State private var modelError: String?

    private var isCurating: Bool {
        session.hostSettings.supportsShownModels && session.hostSettings.config != nil
    }

    private var savedShown: [String] { session.hostSettings.shownModels(for: providerID) }
    private var shown: [String] { pendingShown ?? savedShown }
    private var shownCount: Int { ShownModels.count(models, shown: shown) }

    private var orderedModels: [AgentModelDefinition] {
        guard isCurating else { return models }
        return ShownModels.arrangeFirst(models, shown: arrangement ?? savedShown)
    }

    var body: some View {
        let ordered = orderedModels
        SettingsSectionLabel(title: "Discovered")
        if let modelError {
            InlineBanner(.failure, title: modelError)
                .padding(.horizontal, Space.lg)
        }
        RowGroup {
            if models.isEmpty {
                Text(emptyText)
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.secondaryInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, Space.lg)
                    .frame(minHeight: 52)
            } else {
                if isCurating {
                    ShownModelsBar(count: shownCount, onReset: reset)
                    RowDivider()
                }
                ForEach(ordered.enumerated(), id: \.element.id) { index, model in
                    if isCurating {
                        ShownModelRow(model: model, isChecked: shown.contains(model.id)) {
                            toggle(model)
                        }
                    } else {
                        DiscoveredModelRow(model: model)
                    }
                    if index < ordered.count - 1 { RowDivider() }
                }
            }
        }
        .task(id: isCurating) {
            if isCurating, arrangement == nil {
                arrangement = savedShown
            }
        }
        Text(footerText)
            .font(.paseo(.footnote))
            .foregroundStyle(Palette.secondaryInk)
            .padding(.leading, Space.lg)
    }

    private var footerText: String {
        isCurating
            ? "Checked models show first in pickers. Search still finds the rest."
            : "Models the host probes for this provider. Read-only; the host owns the catalogue."
    }

    // MARK: Shown-model editing

    private func toggle(_ model: AgentModelDefinition) {
        let current = shown
        // Freeze the order before the first check so rows never move under the pointer.
        if arrangement == nil { arrangement = current }
        persist(ShownModels.toggle(current, model.id))
    }

    private func reset() {
        let previous = shown
        persist([])
        arrangement = []
        toast?.show("Showing all models", undo: {
            arrangement = previous
            persist(previous)
        })
    }

    /// Writes the whole `shownModels` array for this provider (a per-provider merge, like the
    /// enable switch). No catalogue refresh: showing a model does not change the catalogue.
    private func persist(_ next: [String]) {
        pendingShown = next
        modelError = nil
        var patch = DaemonConfigPatch()
        patch.providers = [providerID: .init(shownModels: next)]
        Task {
            let ok = await session.hostSettings.save(patch)
            if ok {
                if pendingShown == Optional(next) { pendingShown = nil }
                return
            }
            // A newer save is in flight; let it settle rather than clobber it.
            guard pendingShown == Optional(next) else { return }
            pendingShown = nil
            arrangement = session.hostSettings.shownModels(for: providerID)
            modelError = session.hostSettings.error ?? "The host rejected that change."
        }
    }
}
#endif
