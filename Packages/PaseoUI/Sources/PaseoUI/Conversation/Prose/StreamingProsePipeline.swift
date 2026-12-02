import Foundation

/// The structural half of streaming prose: split a growing message into sealed head parts and a
/// stabilized open tail, and reuse the last split when a body pass runs at the same source.
///
/// Shared by `ClaudeRevealProse` and the streaming render harness, so the harness measures the
/// pipeline the view renders instead of a copy. Pure: no SwiftUI, and nothing is stored in the
/// shared prose caches here — the caller owns that.
struct StreamingProsePipeline {
    /// One rendered part. The tail is always the last element, so a moving boundary or a newly
    /// sealed part appends rather than reorders: the first part keeps its key from the first
    /// streamed frame through settle, and so does every part already sealed behind it.
    struct Part: Equatable, Sendable {
        let key: String
        let text: String
        /// UTF-16 offset of the part's first unit in the painted message.
        let baseOffset: Int
        /// The part may still change, so its intermediate text must not enter a shared cache.
        let isOpen: Bool
    }

    private var splitter = StreamingMarkdownSplitter()
    private var stabilizer = StreamingMarkdownStabilizer()
    private var splitSource: String?
    private var splitResult: StreamingMarkdownSplitter.Split?
    private var stabilizedSource: String?
    private var stabilizedResult: String?
    /// True once this pipeline has rendered a live message: settling keeps its part keys.
    private var started = false

    init() {}

    /// `live` is true while text is arriving or the paced backlog is still draining. A message
    /// that never streamed renders as one `whole` part, exactly as history always has.
    mutating func parts(_ source: String, live: Bool) -> [Part] {
        guard live || started else {
            return [Part(key: "whole", text: source, baseOffset: 0, isOpen: false)]
        }
        started = true

        let split: StreamingMarkdownSplitter.Split
        if splitSource == source, let cached = splitResult {
            split = cached
        } else {
            split = splitter.split(source)
            splitSource = source
            splitResult = split
        }

        // While the reply streams, the open tail is closed enough to parse cleanly. Once it has
        // settled the source is final, so paint it exactly as history will.
        let tail: String
        if live {
            if stabilizedSource == split.tail, let cached = stabilizedResult {
                tail = cached
            } else {
                tail = stabilizer.stabilize(split.tail)
                stabilizedSource = split.tail
                stabilizedResult = tail
            }
        } else {
            tail = split.tail
        }

        var parts: [Part] = []
        var start = 0
        for (index, text) in split.head.enumerated() {
            // The last head part can still grow; every earlier one is sealed for good.
            let open = live && index == split.head.count - 1
            parts.append(
                Part(
                    key: "part:\(index)", text: text, baseOffset: start, isOpen: open))
            start += text.utf16.count
        }
        if !tail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || parts.isEmpty {
            parts.append(
                Part(
                    key: "part:\(parts.count)", text: tail, baseOffset: start, isOpen: live))
        }
        return parts
    }
}
