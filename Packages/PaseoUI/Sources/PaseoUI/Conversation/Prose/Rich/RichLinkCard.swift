#if canImport(UIKit)
import LinkPresentation
import MapKit
import PaseoStore
import SwiftUI
import UIKit
import WebKit

/// A link card. One fixed row from the first frame (DESIGN.md §10): the OG thumbnail, the site
/// icon or the link glyph fills a 44 pt well, the title is one callout line and the URL one
/// caption line. The row never grows, so metadata and pixels landing during reading never move
/// the transcript; the full-size image lives in the Safari sheet.
struct RichLinkCard: View {
    let url: String

    @State private var metadata: LPLinkMetadata?
    @State private var hero: UIImage?
    @State private var icon: UIImage?
    @State private var showSafari = false
    @State private var showShare = false
    @Environment(\.richActions) private var richActions
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale

    private var policy: MediaFetchPolicy {
        mediaFetchPolicy(
            kind: .linkPreview, knownBytes: nil,
            condition: richActions?.linkCondition ?? .assumed)
    }

    /// The metadata reads the cache on the first pass: remounts show the title
    /// immediately, and `.task` only fetches what is missing.
    private var resolvedMetadata: LPLinkMetadata? {
        if let metadata { return metadata }
        guard let parsed = URL(string: url) else { return nil }
        return RichLinkMetadataCache.metadata(for: parsed)
    }

    private var heroCacheKey: String { "hero:\(url)" }
    private var iconCacheKey: String { "icon:\(url)" }

    /// The well reads the decoded cache on the first pass, so a revisit draws its picture
    /// instead of flashing the glyph.
    private var resolvedHero: UIImage? {
        hero ?? RichLinkHeroCache.image(for: heroCacheKey)
    }

    private var resolvedIcon: UIImage? {
        icon ?? RichLinkHeroCache.image(for: iconCacheKey)
    }

    private var linkTitle: String {
        if let title = resolvedMetadata?.title, !title.isEmpty { return title }
        return RichContentDetector.domain(for: url)
    }

    private var linkMeta: String {
        RichContentDetector.displayURL(url)
    }

    var body: some View {
        Button {
            showSafari = true
        } label: {
            PaseoCard(content: RichLinkRow(
                thumbnail: resolvedHero, icon: resolvedIcon,
                title: linkTitle, meta: linkMeta))
        }
        .buttonStyle(PaseoCardButtonStyle(reduceMotion: reduceMotion))
        .paseoCardMenu(
            openTitle: "Open",
            onOpen: { showSafari = true },
            onShare: { showShare = true },
            copyTitle: "Copy link",
            copyText: url,
            externalTitle: "Open in Safari",
            externalURL: URL(string: url))
        .paseoCardAccessibility(
            kind: "Link", title: linkTitle, meta: linkMeta, isButton: true)
        .task(id: url) { await loadMetadata() }
        .task(id: heroTaskKey) { await loadHero() }
        .fullScreenCover(isPresented: $showSafari) {
            if let target = URL(string: url) {
                SafariView(url: target).ignoresSafeArea()
            }
        }
        .sheet(isPresented: $showShare) {
            if let target = URL(string: url) {
                ActivityView(items: [target])
            }
        }
    }

    /// The hero task reruns when the metadata lands: its provider is what the load needs,
    /// and the first view would otherwise skip the hero until a later visit.
    private var heroTaskKey: String? {
        guard policy == .automatic, resolvedMetadata?.imageProvider != nil else { return nil }
        return url
    }

    /// Metadata fetches on cheap links only: Low Data Mode gets the plain row
    /// (§12), offline keeps the domain row.
    @MainActor
    private func loadMetadata() async {
        guard policy == .automatic else { return }
        guard let parsed = URL(string: url) else { return }
        if let cached = RichLinkMetadataCache.metadata(for: parsed) {
            metadata = cached
        } else if !RichLinkMetadataCache.missed(parsed) {
            if let fetched = try? await Self.fetchMetadata(for: parsed) {
                RichLinkMetadataCache.store(fetched, for: parsed)
                metadata = fetched
            } else if !Task.isCancelled {
                RichLinkMetadataCache.noteMiss(for: parsed)
            }
        }
        await loadIcon()
    }

    /// One decode per (URL, well bucket): the well is a fixed 44 pt, so its pixels never
    /// depend on the transcript width.
    @MainActor
    private func loadHero() async {
        guard resolvedHero == nil, !RichLinkHeroCache.missed(heroCacheKey) else { return }
        guard let provider = resolvedMetadata?.imageProvider else { return }
        guard let loaded: UIImage = try? await Self.loadImage(from: provider) else {
            RichLinkHeroCache.noteMiss(for: heroCacheKey)
            return
        }
        guard !Task.isCancelled else { return }
        // The provider hands over a full `UIImage` that decodes lazily on main at
        // first draw; thumbnail it off main at the well's pixel size first.
        let pixels = MediaSizing.pixelWidth(points: RichMetrics.mediaWellSize, scale: displayScale)
        guard
            let prepared = await loaded.byPreparingThumbnail(ofSize: CGSize(
                width: pixels, height: pixels))
        else {
            RichLinkHeroCache.noteMiss(for: heroCacheKey)
            return
        }
        RichLinkHeroCache.store(prepared, for: heroCacheKey)
        guard !Task.isCancelled else { return }
        // Pixels arriving over the reserved well: opacity only, never the box.
        withAnimation(Motion.fade.resolved(reduceMotion: reduceMotion)) {
            hero = prepared
        }
    }

    @MainActor
    private func loadIcon() async {
        guard resolvedIcon == nil, !RichLinkHeroCache.missed(iconCacheKey),
            let provider = resolvedMetadata?.iconProvider
        else { return }
        guard let loaded = try? await Self.loadImage(from: provider) else {
            RichLinkHeroCache.noteMiss(for: iconCacheKey)
            return
        }
        guard !Task.isCancelled else { return }
        guard
            let prepared = await loaded.byPreparingThumbnail(ofSize: CGSize(
                width: 96, height: 96))
        else {
            RichLinkHeroCache.noteMiss(for: iconCacheKey)
            return
        }
        RichLinkHeroCache.store(prepared, for: iconCacheKey)
        guard !Task.isCancelled else { return }
        withAnimation(Motion.fade.resolved(reduceMotion: reduceMotion)) {
            icon = prepared
        }
    }

    /// `NSItemProvider.loadObject(ofClass:)` is the async bridge for metadata images.
    /// Runs wherever the provider calls back; pixels hand off below.
    private static func loadImage(from provider: NSItemProvider) async throws -> UIImage {
        try await withCheckedThrowingContinuation { continuation in
            provider.loadObject(ofClass: UIImage.self) { object, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let image = object as? UIImage else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                continuation.resume(returning: image)
            }
        }
    }

    /// LPMetadataProvider only documents the completion-handler API; bridging keeps the
    /// async call site without relying on an undocumented async variant.
    private static func fetchMetadata(for url: URL) async throws -> LPLinkMetadata {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<MetadataBox, Error>) in
            LPMetadataProvider().startFetchingMetadata(for: url) { metadata, error in
                if let error {
                    continuation.resume(throwing: error)
                    return
                }
                guard let metadata else {
                    continuation.resume(throwing: CancellationError())
                    return
                }
                continuation.resume(returning: MetadataBox(value: metadata))
            }
        }.value
    }

    /// `LPLinkMetadata` isn't `Sendable`; the provider hands over a finished object that
    /// nothing mutates afterwards, so it is safe to carry across the completion hop.
    private struct MetadataBox: @unchecked Sendable {
        let value: LPLinkMetadata
    }
}
#endif
