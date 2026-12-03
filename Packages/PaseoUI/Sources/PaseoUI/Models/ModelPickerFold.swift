#if canImport(UIKit)
import PaseoProtocol

/// The "Older models" fold (upstream 9815d68f3b, `partitionProviderModels`): previous releases the
/// host marks `legacy` sit behind a disclosure row after the current models. Picked/shown-first
/// ordering happens before this and is untouched.
enum ModelPickerFold {
    /// Rows to show and rows to fold, in the provider's order. Nothing folds without a legacy flag;
    /// if every model is legacy the whole list stays visible; the default model never folds.
    static func partition(
        _ models: [AgentModelDefinition]
    ) -> (primary: [AgentModelDefinition], folded: [AgentModelDefinition]) {
        let folded = models.filter { $0.legacy == true && $0.isDefault != true }
        guard !folded.isEmpty else { return (models, []) }
        let primary = models.filter { $0.legacy != true || $0.isDefault == true }
        // A catalogue of only previous releases has nothing current to fold them behind.
        guard !primary.isEmpty else { return (models, []) }
        return (primary, folded)
    }

    /// The fold opens when the selected model is inside it, so the current selection is visible
    /// when the picker appears.
    static func selectedIsFolded(
        _ models: [AgentModelDefinition], selectedId: String?
    ) -> Bool {
        guard let selectedId else { return false }
        return partition(models).folded.contains { $0.id == selectedId }
    }
}
#endif
