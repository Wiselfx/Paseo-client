#if canImport(UIKit)
import Foundation
import PaseoStore

/// Forge-aware change-request vocabulary for the Changes and Create-PR surfaces. GitHub speaks
/// about pull requests ("PR"); GitLab speaks about merge requests ("MR"). An absent or unknown
/// forge reads as GitHub, matching the daemon's default and the rest of the workspace UI.
struct ChangeRequestWording: Sendable, Hashable {
    let forge: String?

    init(forge: String? = nil) {
        self.forge = forge
    }

    private var normalizedForge: String {
        let value = forge?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        return value.isEmpty ? "github" : value
    }

    /// GitLab is the only current forge whose change requests are merge requests.
    var isMergeRequest: Bool { normalizedForge == "gitlab" }

    /// Short form for action labels: "PR" or "MR".
    var abbreviation: String { isMergeRequest ? "MR" : "PR" }

    /// Full form for prose and accessibility: "pull request" or "merge request".
    var noun: String { isMergeRequest ? "merge request" : "pull request" }

    var createdToast: String { "\(abbreviation) opened" }

    var viewLabel: String { "View \(abbreviation)" }

    var viewAccessibilityLabel: String { "View \(noun)" }

    var createLabel: String { "Create \(abbreviation)" }

    var createAccessibilityLabel: String { "Create \(noun)" }

    var createSheetTitle: String { "Create \(noun)" }

    var descriptionAccessibilityLabel: String {
        isMergeRequest ? "MR description" : "Pull request description"
    }

    var mergeLabel: String { "Merge \(abbreviation)" }

    var noOpenChangeRequestLabel: String { "\(mergeLabel) — no open \(abbreviation)" }

    var mergeConfirmationTitle: String {
        isMergeRequest ? "Merge MR?" : "Merge pull request?"
    }

    /// The object of the confirmation sentence: "pull request" or "MR".
    var confirmationObject: String { isMergeRequest ? "MR" : "pull request" }

    /// "Merge PR (squash)" / "Merge MR (rebase)".
    func mergeMethodLabel(_ method: PullRequestMergeMethod) -> String {
        "\(mergeLabel) (\(method.rawValue))"
    }
}
#endif
