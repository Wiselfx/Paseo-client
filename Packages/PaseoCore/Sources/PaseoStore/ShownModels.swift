import PaseoProtocol

/// The provider-settings model curation: which models pickers list first. Upstream:
/// `packages/app/src/provider-settings/internal/shown-models.ts`.
public enum ShownModels {
    /// Checking a model adds it after the ones already picked; unchecking removes it.
    public static func toggle(_ shown: [String], _ modelID: String) -> [String] {
        if let index = shown.firstIndex(of: modelID) {
            var next = shown
            next.remove(at: index)
            return next
        }
        return shown + [modelID]
    }

    /// Picked models first, in picked order, then the rest in catalogue order.
    public static func arrangeFirst(
        _ models: [AgentModelDefinition], shown: [String]
    ) -> [AgentModelDefinition] {
        guard !shown.isEmpty else { return models }
        let byID: [String: AgentModelDefinition] = Dictionary(
            models.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let picked = shown.compactMap { byID[$0] }
        let pickedIDs = Set(picked.map(\.id))
        return picked + models.filter { !pickedIDs.contains($0.id) }
    }

    /// Picked models the catalogue still reports; a removed model no longer counts as shown.
    public static func count(_ models: [AgentModelDefinition], shown: [String]) -> Int {
        let ids = Set(models.map(\.id))
        return shown.filter { ids.contains($0) }.count
    }
}
