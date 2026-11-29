#if canImport(UIKit)
import Foundation
import SwiftUI

/// Settings → Help → What's new: the release notes, read from the repository's CHANGELOG.md and
/// rendered in the app instead of sending the reader to a browser. The latest release renders as
/// soon as there is one; the rest of the first page follows immediately, and Show more adds ten
/// at a time. The sheet header links out to the full changelog on the website.
struct WhatsNewSheet: View {
    @Environment(\.openURL) private var openURL
    @State private var loader = ChangelogLoader()
    /// How much of the changelog is on screen. The whole document is thousands of blocks, so the
    /// list is revealed a page at a time rather than built in one pass.
    @State private var visibleCount = 1

    private static let websiteURL = URL(string: "https://paseo.sh/changelog")!

    var body: some View {
        SheetScaffold(
            "What's new", detents: .large,
            trailingToolbar: {
                AnyView(
                    Button {
                        openURL(Self.websiteURL)
                    } label: {
                        Image(systemName: "arrow.up.right.square")
                    }
                    .accessibilityLabel("Full changelog")
                    .accessibilityIdentifier("help.whatsNew.website"))
            }
        ) {
            content
        }
        .task {
            revealFirstPage()
            await loader.load()
            revealFirstPage()
        }
    }

    @ViewBuilder private var content: some View {
        switch loader.state {
        case .loading:
            LoadingState()
                .accessibilityIdentifier("help.whatsNew.loading")
        case .failed:
            EmptyState(
                systemImage: "exclamationmark.triangle",
                title: "Unable to load the changelog",
                message: "Check your connection and try again.",
                action: (title: "Retry", run: { Task { await retry() } }))
                .accessibilityIdentifier("help.whatsNew.error")
        case .ready(let releases):
            releaseList(releases)
        }
    }

    private func releaseList(_ releases: [ChangelogRelease]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: Space.xxxl) {
                ForEach(Array(releases.prefix(visibleCount).indices), id: \.self) { index in
                    WhatsNewRelease(
                        release: releases[index], isCurrent: releases[index].version == appVersion)
                }
                if releases.count > visibleCount {
                    Button("Show more") { visibleCount += 10 }
                        .buttonStyle(.paseoSecondary)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("help.whatsNew.showMore")
                }
            }
            .padding(.horizontal, Space.xl)
            .padding(.vertical, Space.xl)
        }
        .accessibilityIdentifier("help.whatsNew.list")
    }

    private var appVersion: String? {
        guard let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        else { return nil }
        var version = short.trimmingCharacters(in: .whitespacesAndNewlines)
        if version.first == "v" || version.first == "V" { version = String(version.dropFirst()) }
        return version.isEmpty ? nil : version
    }

    private func revealFirstPage() {
        guard case .ready(let releases) = loader.state, visibleCount < 5 else { return }
        visibleCount = min(5, releases.count)
    }

    private func retry() async {
        await loader.retry()
        revealFirstPage()
    }
}

/// One release: its version, date and Installed badge, then the highlights it leads with. A release
/// that has highlights shows them alone until the reader asks for all changes; one without
/// highlights has nothing to stand in for its sections, so it shows them directly.
private struct WhatsNewRelease: View {
    let release: ChangelogRelease
    let isCurrent: Bool

    @State private var showsAllChanges = false

    private var hasHighlights: Bool {
        !release.highlights.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var showsSections: Bool { !hasHighlights || showsAllChanges }

    private var formattedDate: String { ChangelogParser.formatDate(release.date) }

    var body: some View {
        VStack(alignment: .leading, spacing: Space.md) {
            VStack(alignment: .leading, spacing: Space.sm) {
                HStack(alignment: .firstTextBaseline, spacing: Space.sm) {
                    Text(release.version)
                        .font(.paseo(.headline))
                        .foregroundStyle(Palette.ink)
                        .accessibilityAddTraits(.isHeader)
                    if isCurrent { StatePill("Installed", tone: .neutral) }
                    Spacer(minLength: Space.sm)
                    if !formattedDate.isEmpty {
                        Text(formattedDate)
                            .font(.paseo(.footnote))
                            .foregroundStyle(Palette.secondaryInk)
                    }
                }
                Rectangle()
                    .fill(Palette.divider)
                    .frame(height: 1)
                    .accessibilityHidden(true)
            }

            if hasHighlights {
                ChangelogMarkdown(source: release.highlights)
            }

            if hasHighlights, !release.sections.isEmpty {
                Button(showsAllChanges ? "Hide all changes" : "Show all changes") {
                    showsAllChanges.toggle()
                }
                .font(.paseo(.callout, weight: .medium))
                .foregroundStyle(Palette.secondaryInk)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .accessibilityIdentifier("help.whatsNew.toggleChanges")
            }

            if showsSections {
                ForEach(Array(release.sections.indices), id: \.self) { index in
                    ChangelogSectionView(section: release.sections[index])
                }
            }
        }
    }
}

/// A `###` section: its title in the small uppercase label style, then its verbatim Markdown.
private struct ChangelogSectionView: View {
    let section: ChangelogSection

    var body: some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            if !section.title.isEmpty {
                Text(section.title.uppercased())
                    .font(.paseo(.caption, weight: .medium))
                    .foregroundStyle(Palette.secondaryInk)
                    .kerning(0.5)
                    .accessibilityAddTraits(.isHeader)
            }
            if !section.body.isEmpty {
                ChangelogMarkdown(source: section.body)
            }
        }
    }
}

/// The changelog's prose through the app's Markdown renderer. The sheet is a compact surface, so
/// it uses the artifact theme rather than the conversation prose ladder.
private struct ChangelogMarkdown: View {
    let source: String

    @Environment(\.openURL) private var openURL
    @Environment(\.toast) private var toast

    var body: some View {
        ClaudeMarkdownView(
            document: .cached(source), theme: .artifact,
            onAction: { action in
                switch action {
                case .openLink(let url):
                    openURL(url)
                case .image(let image):
                    if let url = URL(string: image.source) { openURL(url) }
                case .copyCode(let content):
                    Clipboard.copy(content, toast: toast)
                default:
                    break
                }
            })
    }
}
#endif
