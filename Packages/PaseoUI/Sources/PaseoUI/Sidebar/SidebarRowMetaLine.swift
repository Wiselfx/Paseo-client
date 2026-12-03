#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// A row's second line: branch, diff stat, age, label chips, then the PR badge and script dots.
/// Its own view so a change here (ages, diff stats, PR state) does not re-run the title's body.
struct SidebarRowMetaLine: View {
    let model: SidebarRowModel

    private var hasVisibleDiffStat: Bool {
        guard model.showDiffStats, let stat = model.workspace.diffStat else { return false }
        return stat.additions > 0 || stat.deletions > 0
    }

    /// The identity run at the head of the line. The project only appears in the status
    /// grouping, where the rows no longer sit under a project header.
    private var hasBranchOrProject: Bool {
        model.showBranch || model.projectName != nil
    }

    var body: some View {
        let workspace = model.workspace
        return HStack(spacing: 4) {
            if model.showBranch {
                Text(model.branchText)
                    .font(.paseo(.codeSmall))
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if let projectName = model.projectName {
                if model.showBranch { Text("·").foregroundStyle(Palette.captionInk) }
                Text(projectName)
                    .font(.paseo(.codeSmall))
                    .foregroundStyle(Palette.tertiaryInk)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            if model.showDiffStats, let stat = workspace.diffStat, stat.additions > 0 || stat.deletions > 0 {
                if hasBranchOrProject { Text("·").foregroundStyle(Palette.captionInk) }
                // The title gives way, the numbers never do (D3 §1).
                DiffStat(added: stat.additions, removed: stat.deletions, compact: true)
                    .fixedSize()
                    .layoutPriority(1)
                    .opacity(0.75)
            }
            if let age = model.ageText {
                if hasBranchOrProject || hasVisibleDiffStat {
                    Text("·").foregroundStyle(Palette.captionInk)
                }
                Text(age)
                    .fixedSize()
                    .layoutPriority(1)
                    .foregroundStyle(Palette.secondaryInk)
            }
            if let summary = model.checkSummary {
                if hasBranchOrProject || hasVisibleDiffStat || model.ageText != nil {
                    Text("·").foregroundStyle(Palette.captionInk)
                }
                SidebarCheckBadge(summary: summary, showsLabel: model.showCheckLabel)
            }
            if let service = model.serviceSummary {
                if hasBranchOrProject || hasVisibleDiffStat || model.ageText != nil
                    || model.checkSummary != nil
                {
                    Text("·").foregroundStyle(Palette.captionInk)
                }
                SidebarServiceBadge(summary: service)
            }
            if !model.labelDefinitions.isEmpty {
                if hasBranchOrProject || hasVisibleDiffStat || model.ageText != nil
                    || model.checkSummary != nil || model.serviceSummary != nil
                {
                    Text("·").foregroundStyle(Palette.captionInk)
                }
                WorkspaceLabelChips(definitions: model.labelDefinitions)
            }
            Spacer(minLength: 6)
            if model.showPRBadge, let pullRequest = workspace.githubRuntime?.pullRequest,
                let number = pullRequest.number
            {
                Text(verbatim: "#\(number)")
                    .font(.paseo(.caption2, weight: .semibold))
                    .foregroundStyle(Self.pullRequestTint(pullRequest))
                    // The number is the identity of the badge: it never gives way, like the
                    // diff counts and the age (D3 §1).
                    .fixedSize()
                    .layoutPriority(1)
            }
            if !model.scriptDots.isEmpty {
                HStack(spacing: 3) {
                    ForEach(0..<model.scriptDots.count, id: \.self) { index in
                        Circle()
                            .fill(model.scriptDots[index] == .running ? Palette.successInk : Palette.failureInk)
                            .frame(width: 5, height: 5)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(model.scriptDotsLabel)
            }
        }
        .font(.paseo(.caption))
        .lineLimit(1)
    }

    private static func pullRequestTint(_ pr: WorkspaceGitHubRuntime.WorkspacePullRequest) -> Color {
        if pr.isMerged { return Palette.unread }
        if pr.isDraft == true { return Palette.tertiaryInk }
        switch pr.state.lowercased() {
        case "open": return Palette.successInk
        case "closed": return Palette.failureInk
        default: return Palette.secondaryInk
        }
    }
}
#endif
