import Foundation

/// The terminal store's outbound queue: every fire-and-forget message leaves in the order it was
/// queued, and adjacent keyboard input for one terminal leaves as one message.
///
/// Order matters because a swiped word reaches the shell as a burst of backspaces followed by the
/// replacement text. Sent as independent tasks the replacement could overtake the backspaces and
/// land in the wrong place; a resize or a subscribe must also stay behind the input queued before
/// it. Coalescing is only ever applied to neighbouring `.input` entries for the same terminal, so
/// the byte stream the PTY sees is identical to the uncoalesced one.
struct TerminalOutbox {
    enum Entry: Sendable {
        /// Keyboard bytes (as UTF-8 text) for one terminal.
        case input(terminalId: String, text: String)
        /// Anything else, delivered in turn.
        case message(@Sendable () async throws -> Void)
    }

    /// The most keyboard text one merged message carries. Merging only happens while a send is in
    /// flight, so there is no flush delay to bound; the cap keeps a stalled send from growing one
    /// string without limit, and a recovered socket gets several ordinary messages.
    static let maxMergedBytes = 4096

    private var entries: [Entry] = []
    /// How many entries the queue is holding, for tests and the pump's idle check.
    var count: Int { entries.count }
    var isEmpty: Bool { entries.isEmpty }

    mutating func append(_ entry: Entry) {
        if case .input(let terminalId, let text) = entry,
            case .input(let lastId, let lastText)? = entries.last, lastId == terminalId,
            lastText.utf8.count + text.utf8.count <= Self.maxMergedBytes
        {
            entries[entries.count - 1] = .input(terminalId: terminalId, text: lastText + text)
            return
        }
        entries.append(entry)
    }

    mutating func take() -> Entry? {
        entries.isEmpty ? nil : entries.removeFirst()
    }
}
