#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Assistant prose as it arrives. While the turn runs, the painted text is paced behind arrival
/// (`PaseoStore.TextReveal`, upstream `text-reveal.ts`): a burst releases over a few frames
/// instead of landing as one jump, and the text simply grows. Nothing on screen fades or sweeps:
/// the earlier character sweep masked the whole tail paragraph and re-faded the last card on every
/// delta, which flickered every line of it while the reply streamed. History never animates.
struct ClaudeRevealProse: View {
    let markdown: String
    let theme: ClaudeMarkdownTheme
    let onAction: (MarkdownAction) -> Void
    /// True while the producing turn is running — i.e. prose is actively arriving.
    let isStreaming: Bool
    /// Renders `![alt](url)` paragraphs: remote images through `MediaPipeline` (the shared
    /// cache, size probe, downsample and SVG path); workspace daemon paths through the same
    /// pipeline via `RichActions` in the environment.
    /// `nil` renders images as text.
    var imageContent: ((MarkdownImage) -> AnyView)? = nil
    /// The timeline row this prose belongs to: keys `RevealLedger`, so a remounted view resumes
    /// its reveal instead of painting the rest at once. Nil paints first sight whole.
    var revealKey: String? = nil
    /// The running turn's newest segment: text the ledger has never seen is paced from the start
    /// (a message that arrived as one delta grows in instead of appearing whole).
    var revealsFresh: Bool = false

    @Environment(\.scenePhase) private var scenePhase
    /// The frame clock runs only for a live turn in the active scene: backgrounding stops
    /// the ticks (upstream's clock is rAF-driven, so a hidden tab stops free of charge).
    /// Keyed into `.task(id:)` below, so a phase flip restarts the task with a fresh key.
    private var pacingActive: Bool { isLive && scenePhase == .active }
    /// The turn has ended but the paced backlog has not: it keeps draining at the same rate
    /// instead of landing in one jump (it used to be released at once).
    @State private var finishing = false
    /// Text is still growing on screen: arriving, or the backlog draining after the turn ended.
    private var isLive: Bool { isStreaming || finishing }
    /// The agent's working directory (J2): `![a](~/shots/a.png)` and `[doc](docs/a.pdf)`
    /// resolve against it. Read here, in the leaf body, once per markdown change (R-1).
    @Environment(\.richActions) private var richActions
    /// The paced reveal (upstream `text-reveal.ts`, policy in `PaseoStore.TextReveal`): while
    /// the turn runs, arrival changes the target and the frame clock below releases the backlog
    /// proportionally — a burst catches up faster instead of jumping. The store keeps the full
    /// text; only this painted slice is paced, so copy, find and scroll geometry stay
    /// consistent with what is on screen. Nil when settled (history paints whole; a live message
    /// starts where `initialReveal` says). Written only while the backlog moves.
    @State private var paced: TextRevealState?

    /// What this update paints. While the turn runs, the slice paces behind arrival: deltas
    /// set the target and the frame clock below releases the backlog, at most once per 60 Hz
    /// frame, so a burst catches up faster instead of jumping (upstream `text-reveal.ts`).
    /// After the turn ends the backlog keeps draining (`finishing`). The store keeps the full text.
    private func paintedSource(markdown: String, isLive: Bool, paced: TextRevealState?) -> String {
        if isLive, let paced {
            return TextReveal.visibleText(paced, streaming: isStreaming)
        }
        if isStreaming {
            return TextReveal.trimmedForStreaming(markdown)
        }
        return markdown
    }

    private struct PieceRef {
        let id: Int
        let piece: RichPiece
        /// UTF-16 offset of the piece's first unit within the rendered piece stream.
        let start: Int
        /// UTF-16 length of the piece's source range.
        let length: Int
        /// The last Markdown piece: the one still arriving while the turn streams.
        var isTailMarkdown: Bool
        /// The trimmed source of a Markdown piece, computed once with the split instead of on every
        /// body pass. Empty for blocks and files.
        let text: String

        /// Stable identity (G1 §1.4): a block is its kind plus its start offset, so a newly
        /// detected block mid-stream never re-runs an older card's entrance; Markdown chunks
        /// keep their positional id.
        var stableIdentity: String {
            switch piece {
            case .markdown: "md:\(id)"
            case .block(let block, _): "block:\(block.cardKindKey):\(start)"
            case .file(let path, _): "file:\(path):\(start)"
            }
        }
    }

    /// One rendered part of the message: a sealed head part, or the open tail. The key is where
    /// the part starts in the message (or "whole" before the splitter finds a boundary), so a
    /// part stays mounted from the first streamed frame to completion.
    private struct StreamPart {
        let key: String
        let refs: [PieceRef]
        /// The open part: only its last Markdown piece may still be arriving.
        let isTail: Bool
    }

    private struct CachedPart {
        let text: String
        let baseOffset: Int
        let openTail: Bool
        let refs: [PieceRef]
    }

    /// The last split, so a body that runs again for the same painted text does not split the
    /// whole message again (W1).
    private final class PieceMemo {
        var source: String?
        var home: String?
        /// CH29: the split depends on whether the path pre-pass yields tokens to references.
        var enablesReferences = false
        var refs: [PieceRef] = []
        /// The open piece's last parse while the turn streams (never stored in the shared cache).
        var tailText: String?
        var tailHome: String?
        var tailReferences: InlineReferenceContext?
        var tailDocument: MarkdownDocumentModel?
        /// Streaming head/tail split (upstream `streaming.ts`): sealed parts keep their split.
        var splitter = StreamingMarkdownSplitter()
        /// The last split, so a body pass at the same painted text does not split again.
        var splitSource: String?
        var splitResult: StreamingMarkdownSplitter.Split?
        /// Stabilizes only the open tail, never a sealed head part.
        var tailStabilizer = StreamingMarkdownStabilizer()
        var tailStabilizeSource: String?
        var tailStabilizeResult: String?
        /// Rich pieces per part, keyed by the part's start offset. A sealed part's text never
        /// changes, so its split is reused for the rest of the message.
        var partCache: [String: CachedPart] = [:]
        var partHome: String?
        var partReferences: InlineReferenceContext?
    }
    @State private var memo = PieceMemo()

    private func pieceRefs(_ source: String) -> [PieceRef] {
        let home = richActions?.homeDirectory
        let references = richActions?.inlineReferences
        let enablesReferences = references?.enablesForgeReferences == true
        if memo.source == source, memo.home == home,
            memo.enablesReferences == enablesReferences
        {
            return memo.refs
        }
        let refs = computePieceRefs(
            source, home: home, references: references, baseOffset: 0, openTail: isLive,
            transient: isLive)
        memo.source = source
        memo.home = home
        memo.enablesReferences = enablesReferences
        memo.refs = refs
        return refs
    }

    /// Split the streaming message, stabilize only its tail, and reuse each sealed part's rich
    /// split. Without a boundary (or when the turn is over) the whole message is one part.
    private func renderParts(_ source: String) -> [StreamPart] {
        guard isStreaming else {
            return [StreamPart(key: "whole", refs: pieceRefs(source), isTail: isLive)]
        }
        let home = richActions?.homeDirectory
        let references = richActions?.inlineReferences
        if memo.partHome != home || memo.partReferences != references {
            memo.partHome = home
            memo.partReferences = references
            memo.partCache.removeAll()
        }

        let split: StreamingMarkdownSplitter.Split
        if memo.splitSource == source, let cached = memo.splitResult {
            split = cached
        } else {
            split = memo.splitter.split(source)
            memo.splitSource = source
            memo.splitResult = split
        }
        var parts: [StreamPart] = []
        var start = 0
        for text in split.head {
            let key = "part:\(start)"
            let refs = partRefs(
                text, key: key, baseOffset: start, openTail: false, transient: false,
                home: home, references: references)
            parts.append(StreamPart(key: key, refs: refs, isTail: false))
            start += text.count
        }

        let tail: String
        if memo.tailStabilizeSource == split.tail, let cached = memo.tailStabilizeResult {
            tail = cached
        } else {
            tail = memo.tailStabilizer.stabilize(split.tail)
            memo.tailStabilizeSource = split.tail
            memo.tailStabilizeResult = tail
        }
        if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parts.isEmpty {
            let refs = partRefs(
                tail, key: "tail", baseOffset: start, openTail: true, transient: true,
                home: home, references: references)
            parts.append(StreamPart(key: "tail", refs: refs, isTail: true))
        }
        return parts
    }

    private func partRefs(
        _ text: String, key: String, baseOffset: Int, openTail: Bool, transient: Bool,
        home: String?, references: InlineReferenceContext?
    ) -> [PieceRef] {
        if let cached = memo.partCache[key], cached.text == text,
            cached.baseOffset == baseOffset, cached.openTail == openTail
        {
            return cached.refs
        }
        let refs = computePieceRefs(
            text, home: home, references: references, baseOffset: baseOffset, openTail: openTail,
            transient: transient)
        memo.partCache[key] = CachedPart(
            text: text, baseOffset: baseOffset, openTail: openTail, refs: refs)
        return refs
    }

    /// A settled piece is parsed once into the shared cache; the open piece of a running turn is
    /// parsed for this view only, so its partial copies never evict settled messages.
    private func document(_ text: String, open: Bool) -> MarkdownDocumentModel {
        let home = richActions?.homeDirectory
        // CH29: forge shorthand and `/command` links resolve from the conversation's workspace
        // and command list. Read in the leaf body, like `home` (R-1).
        let references = richActions?.inlineReferences
        guard open else { return .cached(text, home: home, references: references) }
        if memo.tailText == text, memo.tailHome == home,
            memo.tailReferences == references, let document = memo.tailDocument
        {
            return document
        }
        let document = MarkdownDocumentModel.transient(
            text, home: home, references: references)
        memo.tailText = text
        memo.tailHome = home
        memo.tailReferences = references
        memo.tailDocument = document
        return document
    }

    private func computePieceRefs(
        _ source: String, home: String?, references: InlineReferenceContext?,
        baseOffset: Int, openTail: Bool, transient: Bool
    ) -> [PieceRef] {
        let raw = PaseoPerf.measure("rich.pieces") {
            RichPiecesCache.pieces(
                source, home: home, references: references, transient: transient)
        }
        var refs: [PieceRef] = []
        var offset = baseOffset
        for (index, piece) in raw.enumerated() {
            let length: Int
            switch piece {
            case .markdown(let chunk):
                length = chunk.utf16.count
            case .block(_, let blockLength), .file(_, let blockLength):
                length = blockLength
            }
            defer { offset += length }
            var text = ""
            if case .markdown(let chunk) = piece {
                text = chunk.trimmingCharacters(in: .whitespacesAndNewlines)
                // Whitespace-only Markdown draws nothing: it is left out here, so every row of the
                // body is exactly one view.
                if text.isEmpty { continue }
            }
            refs.append(
                PieceRef(
                    id: index, piece: piece, start: offset, length: length, isTailMarkdown: false,
                    text: text))
        }
        if openTail, let last = refs.lastIndex(where: {
            if case .markdown = $0.piece { true } else { false }
        }) {
            refs[last].isTailMarkdown = true
        }
        return refs
    }

    var body: some View {
        let _ = PaseoPerf.body("RevealProse")
        let _ = PaseoPerf.why(Self.self)
        let source = paintedSource(markdown: markdown, isLive: isLive, paced: paced)
        let parts = renderParts(source)
        VStack(alignment: .leading, spacing: theme.blockSpacing) {
            ForEach(parts, id: \.key) { part in
                ForEach(part.refs, id: \.stableIdentity) { ref in
                    switch ref.piece {
                    case .markdown:
                        ClaudeMarkdownView(
                            document: document(
                                ref.text, open: part.isTail && ref.isTailMarkdown),
                            theme: theme,
                            // Only the open piece can be still arriving. A sealed piece sees
                            // `false` while the turn runs, so its code highlights as soon as its
                            // fence is closed and the turn ending changes one piece, not all of
                            // them (W1: `isStreaming` flipping made every piece unequal at once).
                            imageContent: imageContent,
                            isStreaming: part.isTail && ref.isTailMarkdown,
                            onAction: onAction)
                            .equatable()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    case .block(let block, _):
                        ClaudeRichBlockView(block: block)
                    case .file(let path, _):
                        RichFileCard(path: path)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if isStreaming, paced == nil { paced = initialReveal(markdown) }
        }
        .onChange(of: markdown) { _, newValue in
            guard isLive else { return }
            paced = paced.map { TextReveal.retarget($0, newValue) } ?? initialReveal(newValue)
        }
        .onChange(of: isStreaming) { _, streaming in
            guard !streaming else { return }
            // The backlog drains at the reveal's own rate; only a settled (or backgrounded)
            // reveal is released at once.
            if let current = paced, scenePhase == .active {
                let remaining = TextReveal.retarget(current, markdown)
                if !TextReveal.isSettled(remaining) {
                    paced = remaining
                    finishing = true
                    return
                }
            }
            settle()
        }
        // The reveal's frame clock (upstream `text-reveal.ts:nextTextRevealFrame`). Keyed on
        // the live-and-active flag — not per delta — so one task paces the whole turn; it
        // writes only while the backlog moves and idles without writing once settled (M05:
        // the one view that draws the paced text is the one invalidated). Cancelled on
        // disappear; backgrounding stops it, foregrounding resumes it into the backlog.
        .task(id: pacingActive) {
            guard pacingActive else { return }
            let clock = ContinuousClock()
            var last = clock.now
            var stampMs = 0.0
            var previousMs: Double?
            while !Task.isCancelled {
                // Half the upstream frame rate: each step re-lays-out the turn's cell, and the
                // backlog is released by elapsed time, so a step simply carries two frames' text.
                try? await Task.sleep(for: .seconds(2 * TextReveal.frameIntervalMs / 1000))
                guard !Task.isCancelled else { return }
                let now = clock.now
                let elapsed = now - last
                last = now
                let elapsedMs =
                    Double(elapsed.components.seconds) * 1000
                    + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000
                guard elapsedMs > 0 else { continue }
                stampMs += elapsedMs
                guard
                    let frame = TextReveal.nextFrame(
                        previousFrameAtMs: previousMs, timestampMs: stampMs),
                    let current = paced
                else { continue }
                previousMs = frame.frameAtMs
                // A late step (a layout hitch, a busy main thread) counts as at most three
                // frames: `computeRevealStep` releases the whole backlog once a step reaches its
                // 150 ms horizon, which painted a stall's text in one lump.
                let next = TextReveal.advance(
                    current, elapsedMs: min(frame.elapsedMs, 3 * TextReveal.frameIntervalMs))
                if next.revealed != current.revealed {
                    paced = next
                    if let revealKey { RevealLedger.record(next.revealed, for: revealKey) }
                }
                if !isStreaming, TextReveal.isSettled(next) {
                    settle()
                    return
                }
            }
        }
    }

    /// Where a reveal starts on first sight: where this message's reveal had got if a remounted
    /// view is picking it up, the start for a message the running turn has never shown, and
    /// whole otherwise (history, a conversation opened mid-turn).
    private func initialReveal(_ text: String) -> TextRevealState {
        let length = text.utf16.count
        if let revealKey, let shown = RevealLedger.progress(for: revealKey) {
            return TextRevealState(target: text, revealed: min(shown, length))
        }
        let start = revealsFresh ? 0 : length
        if let revealKey { RevealLedger.record(start, for: revealKey) }
        return TextRevealState(target: text, revealed: start)
    }

    /// The reveal is done: paint the message whole and forget its progress.
    private func settle() {
        paced = nil
        finishing = false
        if let revealKey { RevealLedger.finish(revealKey) }
    }
}
#endif
