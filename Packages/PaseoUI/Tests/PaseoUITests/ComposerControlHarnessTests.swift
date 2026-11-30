import Foundation
import PaseoKit
import PaseoProtocol
import PaseoStore
import QuartzCore
import SwiftUI
import UIKit
import XCTest

@testable import PaseoUI

/// A pass/fail layout harness for the composer's controls, in every state the simulator can drive
/// through production code: idle, typing, multi-line, running (Stop), Fast mode, the queue, an
/// attachment, live dictation, and the draft's collapsed and expanded cards.
///
/// It renders the real `ComposerView` and reads the frames each control records through
/// `ComposerControlProbe` (inert in production). For one row of buttons it asserts:
/// - every control's touch frame is at least the 44 pt target and all heights match;
/// - their centre Ys agree within 0.5 pt;
/// - each painted shape's centre agrees with its touch frame;
/// - the first and last painted shapes sit `sideInset` from the card's edges;
/// - painted shapes in one group are `controlSpacing` apart, evenly;
/// - in the draft pill, the buttons share the field's first line centre.
///
/// It writes `report.md`, `report.json` and one PNG per state to `HARNESS_OUT`, so the numbers
/// and the picture are both in the artifact.
@MainActor
final class ComposerControlHarnessTests: XCTestCase {
    private struct HarnessError: Error, CustomStringConvertible {
        let description: String
    }

    /// One row of controls the scenario should contain, and how to judge it.
    private struct ControlRow {
        let name: String
        /// Probe base ids: `id + ".visual"` and `id + ".hit"`.
        let ids: [String]
        /// Sub-rows whose painted shapes must be evenly and evenly-gapped. The whole row can be
        /// split where a Spacer or a non-button sits (the meter, the waveform).
        let groups: [[String]]
        let visualHeight: CGFloat
        let assertCardInsets: Bool
        /// The draft pill's buttons share their centre with the field's first laid-out line.
        let sharesTextLine: Bool

        init(
            _ name: String, _ ids: [String], groups: [[String]]? = nil,
            visualHeight: CGFloat = 36, assertCardInsets: Bool = true,
            sharesTextLine: Bool = false
        ) {
            self.name = name
            self.ids = ids
            self.groups = groups ?? [ids]
            self.visualHeight = visualHeight
            self.assertCardInsets = assertCardInsets
            self.sharesTextLine = sharesTextLine
        }
    }

    private struct Scenario {
        let name: String
        let screen: HarnessComposerControlScreen
        let rows: [ControlRow]
        let note: String
        /// Shared app-scope state (the attachment tray) is set here, immediately before the
        /// window is hosted: another scenario's setup must not clear it while this one waits.
        var prepare: @MainActor () -> Void = {}
        let cleanup: @MainActor () -> Void
    }

    private struct ControlReport {
        let scenario: String
        let id: String
        let hit: CGRect
        let visual: CGRect
    }

    private struct RowReport {
        let scenario: String
        let row: String
        let count: Int
        let centreSpread: Double
        let hitHeights: String
        let visualHeights: String
        let gaps: String
        let leading: Double
        let trailing: Double
        let textLineOffset: Double
    }

    private static let screen = CGRect(x: 0, y: 0, width: 393, height: 852)
    private static let controlSize: CGFloat = 36
    private static let hitSize: CGFloat = 44
    private static let sideInset: CGFloat = 8
    private static let controlSpacing: CGFloat = 8
    private static let tolerance: CGFloat = 0.5

    private static let leftGroup = ["composer.add", "composer.model", "composer.fast"]
    private static let rightGroup = ["composer.meter", "composer.mic", "composer.primary"]

    private var notes: [String] = []

    // MARK: Test

    func testComposerControlAlignment() async throws {
        let outDirectory =
            ProcessInfo.processInfo.environment["HARNESS_OUT"]
            ?? ProcessInfo.processInfo.environment["TRANSCRIPT_HARNESS_OUT"]
            ?? (NSTemporaryDirectory() as NSString).appendingPathComponent("composer-control-harness")
        try FileManager.default.createDirectory(
            atPath: outDirectory, withIntermediateDirectories: true)

        var scenarios: [Scenario] = try await conversationScenarios()
        scenarios.append(contentsOf: try draftScenarios())

        var controls: [ControlReport] = []
        var rows: [RowReport] = []
        var failures: [String] = []

        for scenario in scenarios {
            let result = try await measure(scenario)
            controls.append(contentsOf: result.controls)
            rows.append(contentsOf: result.rows)
            failures.append(contentsOf: result.failures)
            if let png = result.screenshot {
                try png.write(to: URL(fileURLWithPath: outDirectory)
                    .appendingPathComponent("\(scenario.name).png"))
            }
        }

        let device = UIDevice.current
        let note =
            "Simulator \(device.model) iOS \(device.systemVersion), window "
            + "\(Int(Self.screen.width))x\(Int(Self.screen.height)), dark scheme. "
            + "\(scenarios.count) composer states, real ComposerView; frames read from "
            + "ComposerControlProbe (inert in production). Touch target \(Int(Self.hitSize)), "
            + "painted control \(Int(Self.controlSize)), gap \(Int(Self.controlSpacing)), card "
            + "inset \(Int(Self.sideInset)). Voice mode and full-screen chrome need a daemon or "
            + "are system toolbars, so they are not driven here; their buttons use the same "
            + "control chrome and metrics. Notes: " + notes.joined(separator: "; ") + "."

        let markdown = Self.markdown(controls: controls, rows: rows, failures: failures, note: note)
        try markdown.write(
            toFile: (outDirectory as NSString).appendingPathComponent("report.md"), atomically: true,
            encoding: .utf8)
        let jsonURL = URL(fileURLWithPath: outDirectory).appendingPathComponent("report.json")
        try JSONSerialization.data(
            withJSONObject: Self.json(controls: controls, rows: rows, failures: failures, note: note),
            options: [.prettyPrinted, .sortedKeys]
        ).write(to: jsonURL)

        print(markdown)
        let attachment = XCTAttachment(string: markdown)
        attachment.name = "report.md"
        attachment.lifetime = .keepAlways
        add(attachment)

        XCTAssertTrue(
            failures.isEmpty,
            "composer controls are not aligned:\n" + failures.joined(separator: "\n"))
    }

    // MARK: Scenarios

    private func conversationScenarios() async throws -> [Scenario] {
        var out: [Scenario] = []

        func conversation(
            _ name: String, draft: String, agent: SyntheticHistory.AgentSeed? = nil,
            queue: Bool = false, attachment: Bool = false, dictation: Bool = false,
            rows: [ControlRow], note: String
        ) async throws -> Scenario {
            let (session, store, controller) = try await makeConversation(agent: agent)
            controller.composerQueue = ComposerQueueStore(fileURL: nil)
            store.draft = draft
            if queue {
                controller.composerQueue.mutate(store.agentId) {
                    $0.enqueue("Queued message")
                }
            }
            if dictation {
                controller.dictation.startHarnessListening()
            }
            let screen = HarnessComposerControlScreen(
                subject: .conversation(store: store, controller: controller), focused: false)
            return Scenario(
                name: name, screen: screen, rows: rows, note: note,
                prepare: {
                    guard attachment else { return }
                    controller.attachmentStore.clearAll(for: store.agentId, store: store)
                    controller.attachmentStore.addWorkspaceFile(
                        WorkspaceFileAttachment(path: "Sources/App/File1.swift"),
                        to: store.agentId)
                },
                cleanup: {
                    controller.dictation.cancel()
                    controller.attachmentStore.clearAll(for: store.agentId, store: store)
                    withExtendedLifetime(session) {}
                })
        }

        let controlRow = ControlRow(
            "controls",
            ["composer.add", "composer.model", "composer.meter", "composer.mic",
             "composer.primary"],
            groups: [
                ["composer.add", "composer.model"],
                ["composer.meter", "composer.mic", "composer.primary"],
            ])
        let fastControlRow = ControlRow(
            "controls",
            ["composer.add", "composer.model", "composer.fast", "composer.meter",
             "composer.mic", "composer.primary"],
            groups: [
                ["composer.add", "composer.model", "composer.fast"],
                ["composer.meter", "composer.mic", "composer.primary"],
            ])

        out.append(try await conversation(
            "conversation-idle", draft: "", agent: .init(), rows: [controlRow],
            note: "empty draft, idle agent; unavailable primary"))
        out.append(try await conversation(
            "conversation-typing", draft: "Hello there", agent: .init(), rows: [controlRow],
            note: "one-line draft; Send primary"))
        out.append(try await conversation(
            "conversation-multiline",
            draft: "Please look at the composer controls.\nThey should line up.\nThis is the third line.\nAnd a fourth.\nAnd a fifth.",
            agent: .init(), rows: [controlRow],
            note: "five-line draft; Send primary"))
        out.append(try await conversation(
            "conversation-running", draft: "",
            agent: .init(activeTurnId: "turn-0"), rows: [controlRow],
            note: "agent running; Stop primary"))
        out.append(try await conversation(
            "conversation-fast", draft: "", agent: .init(fastMode: true),
            rows: [fastControlRow], note: "Fast mode chip shown"))
        out.append(try await conversation(
            "conversation-queue", draft: "", agent: .init(activeTurnId: "turn-0"), queue: true,
            rows: [
                ControlRow(
                    "queue", ["composer.queue.edit", "composer.queue.send"],
                    assertCardInsets: false),
                controlRow,
            ],
            note: "one queued message above the card"))
        out.append(try await conversation(
            "conversation-attachment", draft: "", agent: .init(), attachment: true,
            rows: [
                ControlRow(
                    "attachment", ["composer.attachment.remove"], visualHeight: 20,
                    assertCardInsets: false),
                controlRow,
            ],
            note: "workspace-file attachment pill in the tray"))
        out.append(try await conversation(
            "conversation-dictation", draft: "", agent: .init(), dictation: true,
            rows: [
                ControlRow(
                    "dictation",
                    ["composer.dictation.cancel", "composer.dictation.insert",
                     "composer.dictation.insertAndSend"],
                    groups: [
                        ["composer.dictation.cancel"],
                        ["composer.dictation.insert", "composer.dictation.insertAndSend"],
                    ]),
            ],
            note: "live dictation overlay (harness seam); cancel + insert + send"))
        return out
    }

    private func draftScenarios() throws -> [Scenario] {
        let page = try SyntheticHistory.page(turns: 1)
        let session = HostSession(client: SyntheticDaemonClient(page: page))
        let collapsedDraft = DraftSession(workspaceId: nil, cwd: "/work/repo")
        let expandedDraft = DraftSession(workspaceId: nil, cwd: "/work/repo")
        expandedDraft.text = "A draft long enough that the card is open and the control row shows."
        return [
            Scenario(
                name: "draft-collapsed",
                screen: HarnessComposerControlScreen(
                    subject: .draft(draft: collapsedDraft, session: session), focused: false),
                rows: [
                    ControlRow(
                        "pill", ["composer.add", "composer.mic"],
                        groups: [["composer.add"], ["composer.mic"]],
                        sharesTextLine: true)
                ],
                note: "blank, unfocused draft pill: add and mic share the text line",
                cleanup: { withExtendedLifetime(session) {} }),
            Scenario(
                name: "draft-expanded",
                screen: HarnessComposerControlScreen(
                    subject: .draft(draft: expandedDraft, session: session), focused: false),
                rows: [
                    ControlRow(
                        "controls", ["composer.add", "composer.model", "composer.mic",
                                     "composer.primary"],
                        groups: [
                            ["composer.add", "composer.model"],
                            ["composer.mic", "composer.primary"],
                        ])
                ],
                note: "draft with text: two-row card, no context meter",
                cleanup: { withExtendedLifetime(session) {} }),
        ]
    }

    private func makeConversation(
        agent: SyntheticHistory.AgentSeed?
    ) async throws -> (HostSession, ConversationStore, ChatController) {
        let page = try SyntheticHistory.page(turns: 1, agent: agent)
        let session = HostSession(client: SyntheticDaemonClient(page: page))
        let store = session.conversation(for: SyntheticHistory.agentId)
        var waited = 0
        while store.phase != .ready && waited < 500 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        guard store.phase == .ready else {
            throw HarnessError(description: "store never became ready: \(store.phase)")
        }
        let controller = ChatController(session: session, store: store)
        return (session, store, controller)
    }

    // MARK: Measure

    private struct Measurement {
        let controls: [ControlReport]
        let rows: [RowReport]
        let failures: [String]
        let screenshot: Data?
    }

    private func measure(_ scenario: Scenario) async throws -> Measurement {
        scenario.prepare()
        ComposerControlProbe.reset()
        ComposerControlProbe.active = true
        defer {
            ComposerControlProbe.active = false
            scenario.cleanup()
        }

        let host = UIHostingController(rootView: scenario.screen)
        let window: UIWindow
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            window = UIWindow(windowScene: scene)
            window.frame = Self.screen
        } else {
            window = UIWindow(frame: Self.screen)
        }
        window.traitOverrides.userInterfaceStyle = .dark
        window.traitOverrides[ThemeChoiceTrait.self] = .dark
        window.backgroundColor = UIColor(Palette.background)
        window.rootViewController = host
        window.makeKeyAndVisible()
        window.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(500))
        window.layoutIfNeeded()
        host.view.setNeedsLayout()
        try await Task.sleep(for: .milliseconds(250))

        let frames = ComposerControlProbe.frames
        let textLine = ComposerControlProbe.textLine
        let screenshot = Self.render(window)
        window.isHidden = true
        window.rootViewController = nil

        var controls: [ControlReport] = []
        var rows: [RowReport] = []
        var failures: [String] = []
        guard let card = frames["composer.card"] else {
            throw HarnessError(description: "\(scenario.name): the card never reported its frame")
        }

        for row in scenario.rows {
            var hits: [(id: String, frame: CGRect)] = []
            var visuals: [(id: String, frame: CGRect)] = []
            for id in row.ids {
                guard let hit = frames[id + ".hit"], let visual = frames[id + ".visual"] else {
                    failures.append("\(scenario.name)/\(row.name): \(id) did not lay out")
                    continue
                }
                hits.append((id, hit))
                visuals.append((id, visual))
                controls.append(
                    ControlReport(scenario: scenario.name, id: id, hit: hit, visual: visual))
            }
            guard !hits.isEmpty else { continue }

            let centres = hits.map { Double($0.frame.midY) }
            let spread = (centres.max() ?? 0) - (centres.min() ?? 0)
            if spread > Double(Self.tolerance) {
                failures.append(
                    "\(scenario.name)/\(row.name): centre Ys differ by \(Self.f(spread)) pt "
                    + "(\(Self.frames(hits)))")
            }
            for (hit, visual) in zip(hits, visuals) {
                if hit.frame.height < Self.hitSize - Self.tolerance {
                    failures.append(
                        "\(scenario.name)/\(row.name): \(hit.id) touch target is "
                        + "\(Self.f(Double(hit.frame.height))) pt, under 44")
                }
                if abs(visual.frame.midY - hit.frame.midY) > Double(Self.tolerance) {
                    failures.append(
                        "\(scenario.name)/\(row.name): \(hit.id) painted shape is not centred in "
                        + "its touch frame")
                }
                if abs(visual.frame.height - row.visualHeight) > Double(Self.tolerance) {
                    failures.append(
                        "\(scenario.name)/\(row.name): \(hit.id) painted height is "
                        + "\(Self.f(Double(visual.frame.height))) pt, expected "
                        + "\(Self.f(Double(row.visualHeight)))")
                }
            }

            let sorted = visuals.sorted { $0.frame.minX < $1.frame.minX }
            if row.assertCardInsets, let first = sorted.first, let last = sorted.last {
                let leading = Double(first.frame.minX - card.minX)
                let trailing = Double(card.maxX - last.frame.maxX)
                if abs(leading - Double(Self.sideInset)) > Double(Self.tolerance) {
                    failures.append(
                        "\(scenario.name)/\(row.name): leading control is \(Self.f(leading)) pt "
                        + "from the card edge, expected \(Int(Self.sideInset))")
                }
                if abs(trailing - Double(Self.sideInset)) > Double(Self.tolerance) {
                    failures.append(
                        "\(scenario.name)/\(row.name): trailing control is \(Self.f(trailing)) pt "
                        + "from the card edge, expected \(Int(Self.sideInset))")
                }
            }

            var gapText: [String] = []
            for group in row.groups {
                let visual = group.compactMap { id in visuals.first { $0.id == id }?.frame }
                    .sorted { $0.minX < $1.minX }
                guard visual.count > 1 else { continue }
                var gaps: [Double] = []
                for index in 1..<visual.count {
                    gaps.append(Double(visual[index].minX - visual[index - 1].maxX))
                }
                gapText.append(gaps.map(Self.f).joined(separator: ","))
                for gap in gaps {
                    if abs(gap - Double(Self.controlSpacing)) > Double(Self.tolerance) {
                        failures.append(
                            "\(scenario.name)/\(row.name): painted gap is \(Self.f(gap)) pt, "
                            + "expected \(Int(Self.controlSpacing))")
                    }
                }
                if let first = gaps.first,
                    gaps.contains(where: { abs($0 - first) > Double(Self.tolerance) })
                {
                    failures.append(
                        "\(scenario.name)/\(row.name): painted gaps are not even "
                        + "(\(gaps.map(Self.f).joined(separator: ", ")))")
                }
            }

            var textLineOffset = Double.nan
            if row.sharesTextLine, let textLine {
                textLineOffset = centres.map { abs($0 - Double(textLine.midY)) }.max() ?? .nan
                if textLineOffset > Double(Self.tolerance) {
                    failures.append(
                        "\(scenario.name)/\(row.name): buttons are \(Self.f(textLineOffset)) pt "
                        + "off the field's first line centre")
                }
            }

            let leading = row.assertCardInsets
                ? Double((sorted.first?.frame.minX ?? card.minX) - card.minX) : .nan
            let trailing = row.assertCardInsets
                ? Double(card.maxX - (sorted.last?.frame.maxX ?? card.maxX)) : .nan
            rows.append(
                RowReport(
                    scenario: scenario.name, row: row.name, count: hits.count,
                    centreSpread: spread,
                    hitHeights: hits.map { Self.f(Double($0.frame.height)) }.joined(separator: ","),
                    visualHeights: visuals.map { Self.f(Double($0.frame.height)) }
                        .joined(separator: ","),
                    gaps: gapText.joined(separator: " | "),
                    leading: leading, trailing: trailing, textLineOffset: textLineOffset))

            notes.append(
                "\(scenario.name)/\(row.name): \(Self.frames(hits)); card "
                + "\(Self.f(Double(card.minX)))..\(Self.f(Double(card.maxX)))")
        }

        return Measurement(
            controls: controls, rows: rows, failures: failures,
            screenshot: screenshot.pngData())
    }

    // MARK: Render and format

    /// The window's layer tree. `drawHierarchy` does not draw SwiftUI into the test host's bitmap,
    /// but SwiftUI's shapes and text do live in its layers, which is what a control is.
    private static func render(_ window: UIWindow) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: window.bounds, format: format)
        return renderer.image { context in
            window.layer.render(in: context.cgContext)
        }
    }

    private static func f(_ value: Double) -> String {
        value.isFinite
            ? value.formatted(.number.precision(.fractionLength(1)))
            : "n/a"
    }

    private static func frames(_ hits: [(id: String, frame: CGRect)]) -> String {
        hits.map { "\($0.id) y=\(f(Double($0.frame.midY)))" }.joined(separator: ", ")
    }

    // MARK: Report

    private static func markdown(
        controls: [ControlReport], rows: [RowReport], failures: [String], note: String
    ) -> String {
        var out = "# Composer control harness report\n\n\(note)\n\n"
        out += failures.isEmpty
            ? "**All alignment assertions passed.**\n\n"
            : "**\(failures.count) assertion(s) failed.**\n\n"
        if !failures.isEmpty {
            out += "## Failures\n\n"
            for failure in failures { out += "- \(failure)\n" }
            out += "\n"
        }
        out +=
            "`centre spread` is max centre Y minus min centre Y in a row; `gaps` lists the painted "
            + "gaps between adjacent controls in each asserted group; `leading`/`trailing` are the "
            + "painted edges' distance to the card; `text line` is the worst button-to-first-line "
            + "centre offset.\n\n"
        out += "| state | row | buttons | centre spread | hit heights | painted heights | gaps | leading | trailing | text line |\n"
        out += "|---|---|---|---|---|---|---|---|---|---|\n"
        for row in rows {
            out +=
                "| \(row.scenario) | \(row.row) | \(row.count) | \(f(row.centreSpread)) | "
                + "\(row.hitHeights) | \(row.visualHeights) | \(row.gaps) | \(f(row.leading)) | "
                + "\(f(row.trailing)) | \(f(row.textLineOffset)) |\n"
        }
        out += "\n## Every control\n\n"
        out += "| state | control | hit frame | hit centre Y | hit h | painted frame | painted centre Y | painted h |\n"
        out += "|---|---|---|---|---|---|---|---|\n"
        for control in controls {
            out +=
                "| \(control.scenario) | \(control.id) | \(rect(control.hit)) | "
                + "\(f(Double(control.hit.midY))) | \(f(Double(control.hit.height))) | "
                + "\(rect(control.visual)) | \(f(Double(control.visual.midY))) | "
                + "\(f(Double(control.visual.height))) |\n"
        }
        return out
    }

    private static func rect(_ rect: CGRect) -> String {
        "(\(f(Double(rect.minX))), \(f(Double(rect.minY))), "
            + "\(f(Double(rect.width)))x\(f(Double(rect.height))))"
    }

    private static func json(
        controls: [ControlReport], rows: [RowReport], failures: [String], note: String
    ) -> [String: Any] {
        let encodedControls: [[String: Any]] = controls.map { control in
            [
                "state": control.scenario, "control": control.id,
                "hit": dict(control.hit), "visual": dict(control.visual),
            ]
        }
        let encodedRows: [[String: Any]] = rows.map { row in
            [
                "state": row.scenario, "row": row.row, "buttons": row.count,
                "centreSpread": number(row.centreSpread), "hitHeights": row.hitHeights,
                "paintedHeights": row.visualHeights, "gaps": row.gaps,
                "leading": number(row.leading), "trailing": number(row.trailing),
                "textLineOffset": number(row.textLineOffset),
            ]
        }
        return [
            "note": note, "failures": failures, "rows": encodedRows, "controls": encodedControls,
        ]
    }

    private static func dict(_ rect: CGRect) -> [String: Any] {
        [
            "x": number(Double(rect.minX)), "y": number(Double(rect.minY)),
            "width": number(Double(rect.width)), "height": number(Double(rect.height)),
            "midY": number(Double(rect.midY)),
        ]
    }

    private static func number(_ value: Double) -> Any {
        value.isFinite ? value : NSNull()
    }
}
