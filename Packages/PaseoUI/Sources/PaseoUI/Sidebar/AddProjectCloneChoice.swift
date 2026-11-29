#if canImport(UIKit)
import PaseoStore

/// A row in the Clone tab: a search result or something the user typed (a Git URL, or
/// `owner/repo` at one of the two protocols). Mirrors upstream `GithubRepositoryChoice`.
struct CloneChoice: Identifiable, Equatable, Sendable {
    let id: String
    let nameWithOwner: String
    let cloneURL: String
    let cloneProtocol: GithubCloneProtocol?
    let description: String?
    let visibility: GithubRepositoryVisibility?
    let updatedAt: String?

    init(repository: GithubRepository) {
        id = "repo:\(repository.id)"
        nameWithOwner = repository.nameWithOwner
        cloneURL = repository.cloneUrl
        cloneProtocol = nil
        description = repository.description
        visibility = repository.visibility
        updatedAt = repository.updatedAt
    }

    init(
        id: String, nameWithOwner: String, cloneURL: String,
        cloneProtocol: GithubCloneProtocol?, description: String?,
        visibility: GithubRepositoryVisibility?, updatedAt: String?
    ) {
        self.id = id
        self.nameWithOwner = nameWithOwner
        self.cloneURL = cloneURL
        self.cloneProtocol = cloneProtocol
        self.description = description
        self.visibility = visibility
        self.updatedAt = updatedAt
    }

    var title: String {
        guard let cloneProtocol else { return nameWithOwner }
        return "\(nameWithOwner) via \(cloneProtocol.rawValue.uppercased())"
    }

    var accessibilityLabel: String { "\(title), select" }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}
#endif
