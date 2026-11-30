#if canImport(UIKit)
import PaseoProtocol

/// Which profile surface the model picker presents: the host's roster, a create form seeded from a
/// model row, or one profile's editor. The new id is carried for the create form so a rebuild of
/// the sheet does not mint a different profile.
enum ProfilePickerSheet: Identifiable {
    case list
    case create(seed: AgentProfileSeed, newId: String)
    case edit(AgentProfile)

    var id: String {
        switch self {
        case .list: "list"
        case .create(let seed, _): "create.\(seed.provider).\(seed.modelId).\(seed.name)"
        case .edit(let profile): "edit.\(profile.id)"
        }
    }
}
#endif
