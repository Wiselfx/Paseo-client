#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI
import UIKit

/// A plan, recorded in history or awaiting approval: the outcome label behind a disclosure, and
/// the Markdown body. Ported from `app/src/components/plan-card.tsx`.
///
/// The outcome picks the label and the starting state: a rejected or canceled plan starts
/// collapsed, an approved or pending one open. A resolution starts a fresh presentation state
/// (upstream remounts the card on `outcome`), so the card toggled here never stays open across
/// an answer it no longer describes.
struct PlanCard<Footer: View>: View {
    var title: String?
    var description: String?
    let text: String
    var outcome: PlanOutcome?
    let footer: Footer

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    @Environment(\.richActions) private var richActions
    @Environment(\.toast) private var toast
    @State private var expanded: Bool

    init(
        title: String? = nil, description: String? = nil, text: String,
        outcome: PlanOutcome? = nil, @ViewBuilder footer: () -> Footer
    ) {
        self.title = title
        self.description = description
        self.text = text
        self.outcome = outcome
        self.footer = footer()
        _expanded = State(initialValue: Self.startsExpanded(outcome))
    }

    /// Everything except a resolved rejection starts open, so the plan read on arrival stays
    /// readable; a rejection or cancellation is history the reader reopens on purpose.
    private static func startsExpanded(_ outcome: PlanOutcome?) -> Bool {
        switch outcome {
        case .some(.rejected), .some(.canceled): return false
        default: return true
        }
    }

    /// Upstream labels (`app/src/i18n/resources/en.ts:259-270`): a title only stands in for the
    /// pending proposal; every resolution names itself.
    private var resolvedTitle: String {
        switch outcome {
        case .some(.approved): return String(localized: "Approved plan", bundle: #bundle)
        case .some(.rejected): return String(localized: "Rejected plan", bundle: #bundle)
        case .some(.canceled): return String(localized: "Canceled plan", bundle: #bundle)
        case .some(.pending), .none: return title ?? String(localized: "Plan", bundle: #bundle)
        }
    }

    var body: some View {
        PaseoCard(content:
            VStack(alignment: .leading, spacing: Space.sm) {
                header
                if expanded {
                    VStack(alignment: .leading, spacing: Space.sm) {
                        if let description, !description.isEmpty {
                            Text(description)
                                .font(.paseo(.callout))
                                .foregroundStyle(Palette.secondaryInk)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ClaudeMarkdownView(
                            document: .cached(
                                text, home: richActions?.homeDirectory,
                                references: richActions?.inlineReferences),
                            theme: ClaudeProse.theme(), onAction: handleMarkdownAction)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
                footer
            })
        .onChange(of: outcome) { _, new in
            expanded = Self.startsExpanded(new)
        }
    }

    private var header: some View {
        Button {
            withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
                expanded.toggle()
            }
        } label: {
            HStack(spacing: Space.sm) {
                ClaudeTurnChevron(expanded: expanded)
                Text(resolvedTitle)
                    .font(.paseo(.callout, weight: .medium))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(minHeight: Metrics.hitSize)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(resolvedTitle)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
        .paseoFeedback(.selection, trigger: expanded)
    }

    /// Links leave through the environment; copy and preview go through the conversation's card
    /// verbs (`RichActions`), falling straight to the pasteboard in a preview with no host. The
    /// code block owns only its expand sheet, so these two must be answered here or their
    /// buttons would be dead (`MarkdownCodeBlock.swift:52-65`).
    private func handleMarkdownAction(_ action: MarkdownAction) {
        switch action {
        case .openLink(let url):
            openURL(url)
        case .copyCode(let code):
            if let richActions {
                richActions.copyText(code)
            } else {
                Clipboard.copy(code)
                Haptics.light()
            }
            toast?.show("Code copied")
        case .previewCode(let language, let content):
            // Only closed html/svg fences offer Preview (`MarkdownCodeBlock.previewLanguage`).
            switch language?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "svg":
                richActions?.openArtifact(
                    ArtifactDocument(kind: .svg(source: content), shareImage: nil))
            case "html":
                richActions?.openArtifact(
                    ArtifactDocument(kind: .html(source: content, fileName: nil), shareImage: nil))
            default:
                break
            }
        default:
            break
        }
    }
}

extension PlanCard where Footer == EmptyView {
    init(
        title: String? = nil, description: String? = nil, text: String, outcome: PlanOutcome? = nil
    ) {
        self.init(title: title, description: description, text: text, outcome: outcome) {
            EmptyView()
        }
    }
}
#endif
