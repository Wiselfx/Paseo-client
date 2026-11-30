import Foundation
import PaseoKit
import PaseoProtocol
import PaseoStore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// A measurement, not a pass/fail test: it renders the real `ChatScreen` (real transcript, real
/// composer and tracks strip) in a window, scrolls a long transcript well away from the end so
/// "Back to the end" is offered, and reports where the button landed in window points. It fails
/// only when the harness itself cannot run.
///
/// For each window size and composer state it reports the button's frame, how far its centre is
/// from the window's centre, the gap between its bottom and the composer card's top (negative is
/// overlap), its overlap with the card and the tracks strip, and its distance from the home
/// indicator. The frames come from `ComposerControlProbe` (inert in production).
///
/// Keyboard: the test focuses the composer's text view and reports whether the system keyboard
/// showed. The simulator may keep it hidden when a hardware keyboard is connected; the row says so.
@MainActor
final class BackToEndPlacementHarnessTests: XCTestCase {
    private struct HarnessError: Error, CustomStringConvertible {
        let description: String
    }

    private struct Size {
        let name: String
        let frame: CGRect
    }

    private struct Composer {
        let name: String
        let draft: String
        let keyboard: Bool
        /// The conversation reports a task list, so the tracks strip shows its tasks pill.
        var pill = false
    }

    private struct Row {
        let size: String
        let composer: String
        let shown: Bool
        let keyboardShown: Bool
        let keyboardTop: Double
        let offset: Double
        let maxOffset: Double
        let button: CGRect
        let card: CGRect
        let tracks: CGRect
        let windowSize: CGSize
        let safeBottom: Double
        var buttonDx: Double { Double(button.midX - windowSize.width / 2) }
        var gapToCard: Double { Double(card.minY - button.maxY) }
        var gapToTracks: Double { Double(tracks.minY - button.maxY) }
        var overlapCard: Double { Self.area(button.intersection(card)) }
        var overlapTracks: Double { Self.area(button.intersection(tracks)) }
        var homeTop: Double { Double(windowSize.height) - safeBottom }
        var bottomVsHome: Double { homeTop - Double(button.maxY) }

        private static func area(_ rect: CGRect) -> Double {
            rect.isNull ? 0 : Double(rect.width * rect.height)
        }
    }

    private static let sizes = [
        Size(name: "393x852", frame: CGRect(x: 0, y: 0, width: 393, height: 852)),
        Size(name: "320x568", frame: CGRect(x: 0, y: 0, width: 320, height: 568)),
    ]
    private static let composers = [
        Composer(name: "one-line", draft: "", keyboard: false),
        Composer(
            name: "five-lines",
            draft: "First line of a long message\nsecond line\nthird line\nfourth line\nfifth line",
            keyboard: false),
        Composer(name: "one-line+keyboard", draft: "", keyboard: true),
        Composer(
            name: "five-lines+keyboard",
            draft: "First line of a long message\nsecond line\nthird line\nfourth line\nfifth line",
            keyboard: true),
        Composer(name: "one-line+pill", draft: "", keyboard: false, pill: true),
        Composer(
            name: "five-lines+pill",
            draft: "First line of a long message\nsecond line\nthird line\nfourth line\nfifth line",
            keyboard: false, pill: true),
    ]

    private var notes: [String] = []

    func testBackToEndPlacement() async throws {
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("back-to-end-harness")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        let turnCount = 40
        let (session, store) = try await makeStore(turnCount: turnCount, pill: false)
        let (pillSession, pillStore) = try await makeStore(turnCount: turnCount, pill: true)

        ComposerControlProbe.active = true
        defer { ComposerControlProbe.active = false }

        var rows: [Row] = []
        for size in Self.sizes {
            for composer in Self.composers {
                rows.append(
                    try await measure(
                        size: size, composer: composer,
                        session: composer.pill ? pillSession : session,
                        store: composer.pill ? pillStore : store))
            }
        }

        let device = UIDevice.current
        let note =
            "Simulator \(device.model) iOS \(device.systemVersion), \(turnCount) synthetic turns, "
            + "real ChatScreen. Frames are window points from ComposerControlProbe. Gap is the "
            + "card's top minus the button's bottom; negative is overlap. Notes: "
            + notes.joined(separator: "; ") + "."
        let markdown = Self.markdown(rows: rows, note: note)
        try markdown.write(
            toFile: (outDirectory as NSString).appendingPathComponent("backtoend-placement.md"), atomically: true,
            encoding: .utf8)
        let jsonURL = URL(fileURLWithPath: outDirectory).appendingPathComponent("backtoend-placement.json")
        try JSONSerialization.data(
            withJSONObject: Self.json(rows: rows, note: note),
            options: [.prettyPrinted, .sortedKeys]
        ).write(to: jsonURL)

        print(markdown)
        let attachment = XCTAttachment(string: markdown)
        attachment.name = "report.md"
        attachment.lifetime = .keepAlways
        add(attachment)
        withExtendedLifetime((session, pillSession)) {}
    }

    /// A store built from the synthetic history; `pill` adds a task list to the last turn.
    private func makeStore(turnCount: Int, pill: Bool) async throws -> (HostSession, ConversationStore) {
        var perTurn = (0..<turnCount).map { SyntheticHistory.items(forTurn: $0) }
        if pill {
            perTurn[turnCount - 1].append([
                "type": "todo",
                "items": [["text": "Check the placement", "completed": false, "status": "in_progress"]],
            ])
        }
        let page = try SyntheticHistory.page(turnItems: perTurn, agent: nil)
        let session = HostSession(client: SyntheticDaemonClient(page: page))
        let store = session.conversation(for: SyntheticHistory.agentId)
        var waited = 0
        while store.phase != .ready && waited < 500 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        guard store.phase == .ready, store.turns.count == turnCount else {
            throw HarnessError(description: "store not ready: \(store.phase), \(store.turns.count) turns")
        }
        return (session, store)
    }

    /// The auto-hide timeline on the real screen: the button is offered and awake when a scroll
    /// begins, still awake just after it rests, asleep once the rest period has passed, awake
    /// again with the next scroll, and gone after a tap. The state is the controller's, so this
    /// also proves the view's rest timer ran (nothing else clears `isAwake`).
    func testAutoHideTimeline() async throws {
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("back-to-end-harness")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)
        let (session, store) = try await makeStore(turnCount: 40, pill: false)
        ComposerControlProbe.active = true
        defer { ComposerControlProbe.active = false }
        let frame = CGRect(x: 0, y: 0, width: 393, height: 852)
        let (window, _, collectionView, engine) = try await mountChat(
            size: frame, session: session, store: store)
        guard let controller = engine.controller else {
            throw HarnessError(description: "the engine has no controller")
        }

        var log: [(String, Bool, Bool, Int)] = []
        func snap(_ label: String) {
            let state = controller.backToEnd
            log.append((label, state.isShowing, state.isVisible, state.restGeneration))
        }
        snap("at the end")

        engine.scrollViewWillBeginDragging(collectionView)
        collectionView.contentOffset = CGPoint(
            x: 0, y: max(engine.minOffsetY, engine.maxOffsetY - 3000))
        try await Task.sleep(for: .milliseconds(200))
        snap("dragging, away")
        // A long drag must not hide it: well past the rest period with the finger down.
        try await Task.sleep(for: .milliseconds(2000))
        snap("still dragging, 2.2 s in")
        engine.scrollViewDidEndDragging(collectionView, willDecelerate: false)
        try await Task.sleep(for: .milliseconds(300))
        snap("rested 0.3 s")
        try await Task.sleep(for: .milliseconds(900))
        snap("rested 1.2 s")
        try await Task.sleep(for: .milliseconds(900))
        snap("rested 2.1 s")

        // Touch the scroll again, but let go before the rest period: a stale timer must not fire.
        engine.scrollViewWillBeginDragging(collectionView)
        try await Task.sleep(for: .milliseconds(100))
        snap("scrolling again")
        engine.scrollViewDidEndDragging(collectionView, willDecelerate: false)
        try await Task.sleep(for: .milliseconds(1000))
        snap("second rest 1.0 s")
        engine.scrollViewWillBeginDragging(collectionView)
        try await Task.sleep(for: .milliseconds(1000))
        snap("third touch, 1.0 s later")
        engine.scrollViewDidEndDragging(collectionView, willDecelerate: false)
        try await Task.sleep(for: .milliseconds(2000))
        snap("third rest 2.0 s")

        controller.returnToEnd()
        try await Task.sleep(for: .milliseconds(200))
        snap("after the tap")

        var markdown = "# Back to the end: auto-hide timeline\n\n"
        markdown += "| moment | offered | visible | rest generation |\n|---|---|---|---|\n"
        for entry in log { markdown += "| \(entry.0) | \(entry.1) | \(entry.2) | \(entry.3) |\n" }
        try markdown.write(
            toFile: (outDirectory as NSString).appendingPathComponent("autohide.md"),
            atomically: true, encoding: .utf8)
        print(markdown)
        let attachment = XCTAttachment(string: markdown)
        attachment.name = "autohide.md"
        attachment.lifetime = .keepAlways
        add(attachment)

        window.isHidden = true
        window.rootViewController = nil
        withExtendedLifetime(session) {}
    }

    // MARK: One scenario

    private func measure(
        size: Size, composer: Composer, session: HostSession, store: ConversationStore
    ) async throws -> Row {
        store.draft = composer.draft
        ComposerControlProbe.reset()
        let spy = KeyboardSpy()
        spy.start()
        defer { spy.stop() }

        let (window, host, collectionView, engine) = try await mountChat(
            size: size.frame, session: session, store: store)

        if composer.keyboard, let field = Self.findView(ComposerUITextView.self, in: window) {
            _ = field.becomeFirstResponder()
            try await Task.sleep(for: .milliseconds(1500))
        }

        // Scroll well away from the end the way a finger does: begin, move, end.
        engine.scrollViewWillBeginDragging(collectionView)
        let target = max(engine.minOffsetY, engine.maxOffsetY - 3000)
        collectionView.contentOffset = CGPoint(x: 0, y: target)
        try await Task.sleep(for: .milliseconds(150))
        engine.scrollViewDidEndDragging(collectionView, willDecelerate: false)
        try await Task.sleep(for: .milliseconds(500))

        let shown = engine.controller?.showsBackToEnd ?? false
        let frames = ComposerControlProbe.frames
        guard let button = frames["backToEnd"], let card = frames["composer.card"] else {
            throw HarnessError(
                description: "probe frames missing: \(frames.keys.sorted()) for \(size.name)/\(composer.name)")
        }
        let tracks = frames["composer.tracks"] ?? .null
        let row = Row(
            size: size.name, composer: composer.name, shown: shown,
            keyboardShown: spy.endFrame != nil, keyboardTop: Double(spy.endFrame?.minY ?? 0),
            offset: Double(collectionView.contentOffset.y), maxOffset: Double(engine.maxOffsetY),
            button: button, card: card, tracks: tracks, windowSize: size.frame.size,
            safeBottom: Double(host.view.safeAreaInsets.bottom))

        window.isHidden = true
        window.rootViewController = nil
        try await Task.sleep(for: .milliseconds(200))
        return row
    }


    /// The real `ChatScreen` in a window of `size`, with its transcript loaded and resting at the end.
    private func mountChat(
        size: CGRect, session: HostSession, store: ConversationStore
    ) async throws -> (UIWindow, UIHostingController<ChatScreen>, TranscriptCollectionView, TranscriptEngine) {
        let host = UIHostingController(rootView: ChatScreen(session: session, store: store))
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first
        {
            window = UIWindow(windowScene: scene)
            window.frame = size
        } else {
            window = UIWindow(frame: size)
        }
        window.backgroundColor = UIColor(Palette.background)
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()

        var found: TranscriptCollectionView?
        var tries = 0
        while found == nil && tries < 500 {
            found = Self.findView(TranscriptCollectionView.self, in: window)
            if found == nil {
                try await Task.sleep(for: .milliseconds(10))
                tries += 1
            }
        }
        guard let collectionView = found, let engine = collectionView.engine else {
            throw HarnessError(description: "the transcript's collection view never appeared")
        }
        let expected = store.turns.count + 1
        tries = 0
        while engine.items.count < expected && tries < 500 {
            try await Task.sleep(for: .milliseconds(20))
            tries += 1
        }
        guard engine.items.count == expected else {
            throw HarnessError(description: "engine has \(engine.items.count) items, expected \(expected)")
        }
        try await Task.sleep(for: .seconds(1))
        for _ in 0..<2 {
            collectionView.contentOffset = CGPoint(x: 0, y: engine.maxOffsetY)
            try await Task.sleep(for: .milliseconds(400))
        }
        engine.scrollViewDidEndDragging(collectionView, willDecelerate: false)
        try await Task.sleep(for: .milliseconds(300))

        return (window, host, collectionView, engine)
    }

    private static func findView<V: UIView>(_ type: V.Type, in view: UIView) -> V? {
        if let match = view as? V { return match }
        for subview in view.subviews {
            if let found = findView(type, in: subview) { return found }
        }
        return nil
    }

    // MARK: Report

    private static func f(_ value: Double) -> String {
        value.isFinite ? String(format: "%.1f", value) : "n/a"
    }

    private static func rect(_ r: CGRect) -> String {
        r.isNull
            ? "none"
            : "\(f(Double(r.minX))),\(f(Double(r.minY))) \(f(Double(r.width)))x\(f(Double(r.height)))"
    }

    private static func markdown(rows: [Row], note: String) -> String {
        var out = "# Back to the end: placement\n\n\(note)\n\n"
        out += "| size | composer | shown | keyboard (top) | button | dx from centre | card | gap to card | overlap card | tracks | gap to tracks | overlap tracks | safe bottom | button bottom to home top |\n"
        out += "|---|---|---|---|---|---|---|---|---|---|---|---|---|---|\n"
        for r in rows {
            out +=
                "| \(r.size) | \(r.composer) | \(r.shown) | "
                + (r.keyboardShown ? "yes (\(f(r.keyboardTop)))" : "no")
                + " | \(rect(r.button)) | \(f(r.buttonDx)) | \(rect(r.card)) | \(f(r.gapToCard)) | "
                + "\(f(r.overlapCard)) | \(rect(r.tracks)) | \(f(r.gapToTracks)) | "
                + "\(f(r.overlapTracks)) | \(f(r.safeBottom)) | \(f(r.bottomVsHome)) |\n"
        }
        return out
    }

    private static func json(rows: [Row], note: String) -> [String: Any] {
        func dict(_ r: CGRect) -> [String: Double] {
            r.isNull ? [:] : ["x": r.minX, "y": r.minY, "w": r.width, "h": r.height]
        }
        return [
            "note": note,
            "rows": rows.map { r -> [String: Any] in
                [
                    "size": r.size, "composer": r.composer, "shown": r.shown,
                    "keyboardShown": r.keyboardShown, "keyboardTop": r.keyboardTop,
                    "offset": r.offset, "maxOffset": r.maxOffset,
                    "button": dict(r.button), "card": dict(r.card), "tracks": dict(r.tracks),
                    "dxFromCentre": r.buttonDx, "gapToCard": r.gapToCard,
                    "gapToTracks": r.gapToTracks, "overlapCard": r.overlapCard,
                    "overlapTracks": r.overlapTracks, "safeBottom": r.safeBottom,
                    "bottomToHomeTop": r.bottomVsHome,
                ]
            },
        ]
    }
}

/// Records the keyboard's frame when the system shows it.
@MainActor
private final class KeyboardSpy {
    private(set) var endFrame: CGRect?
    private var token: NSObjectProtocol?

    func start() {
        token = NotificationCenter.default.addObserver(
            forName: UIResponder.keyboardDidShowNotification, object: nil, queue: .main
        ) { [weak self] note in
            let frame = (note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?
                .cgRectValue
            MainActor.assumeIsolated { self?.endFrame = frame }
        }
    }

    func stop() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
    }
}
