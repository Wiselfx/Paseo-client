#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// One tool call: the line, and its output when opened. On a wide layout a live shell call opens on
/// its own so its output can be watched, and stays open once it lands; a compact width opens the
/// details in a sheet instead, keeping the row one line. The reader can still fold it, and the
/// turn's end fold removes it with the rest of the work.
struct WorkToolStep: View {
    let call: ToolCall
    let rail: WorkRailPosition
    let isLive: Bool
    let highlighted: Bool
    let findHit: Bool

    @State private var userExpanded: Bool?
    /// The details shown in a sheet on a compact-width phone. A standard iPhone in landscape also
    /// stays compact, so it shows the sheet where upstream's 600 pt breakpoint would inline.
    @State private var detailSheet: ToolCallSheetSelection?
    /// Set once a live shell call has opened this step; `isExpanded` then keeps it open.
    @State private var openedLive = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// Upstream opens tool details in a sheet on its mobile form factor (`tool-call-sheet.tsx`)
    /// and expands them inline only on a wide layout. The size class is that same choice here.
    private var usesDetailSheet: Bool { horizontalSizeClass == .compact }

    private var opensLive: Bool {
        guard isLive, call.status == .running else { return false }
        if case .shell = call.detail { return true }
        return false
    }

    // Once a live shell call has opened, its box stays open when the call lands, so completion
    // changes no height. The turn's end fold removes the box later, in one step. A compact width
    // never opens the box for a running shell: the details are a sheet, so it keeps its one line.
    // A find match is the exception: the find flow cannot open a sheet, so it opens inline.
    private var isExpanded: Bool {
        let reveal = userExpanded ?? (findHit || opensLive || openedLive)
        return reveal && (!usesDetailSheet || findHit)
    }

    var body: some View {
        let wording = WorkToolWording(call)
        let stat = WorkDiffStat.of(call)
        WorkStepFrame(
            icon: WorkIcon(
                kind: wording.icon, running: call.status == .running,
                failed: call.status == .failed),
            rail: rail, highlighted: highlighted
        ) {
            VStack(alignment: .leading, spacing: 0) {
                WorkDisclosureButton(
                    isExpanded: isExpanded,
                    accessibilityLabel: [wording.verb, wording.target].compactMap { $0 }
                        .joined(separator: " "),
                    accessibilityDetails: spokenDetails(stat),
                    action: toggleExpanded
                ) {
                    HStack(spacing: 8) {
                        WorkToolLine(verb: wording.verb, target: wording.target)
                        Spacer(minLength: 4)
                        WorkOutcome(call: call)
                        if let stat {
                            DiffStat(added: stat.added, removed: stat.removed)
                        }
                        ClaudeTurnChevron(expanded: isExpanded)
                    }
                    .frame(minHeight: WorkTimelineMetrics.headerHeight)
                    .contentShape(.rect)
                }
                .accessibilityHint(usesDetailSheet ? "Shows details" : "")
                if isExpanded {
                    ClaudeToolCallDetail(call: call)
                        .padding(.top, 2)
                        .padding(.bottom, 10)
                        .transition(.opacity.combined(with: .offset(y: -2)))
                }
            }
        }
        .paseoFeedback(.selection, trigger: userExpanded)
        .paseoFeedback(.selection, trigger: detailSheet != nil, condition: { _, open in open })
        .onChange(of: opensLive, initial: true) { _, live in
            if live { openedLive = true }
        }
        .sheet(item: $detailSheet, content: ToolCallSheet.init)
    }

    /// What the visible line shows besides the verb and target, which the spoken label replaces.
    private func spokenDetails(_ stat: (added: Int, removed: Int)?) -> [String] {
        var details: [String] = []
        if let outcome = WorkOutcome(call: call).accessibilityText { details.append(outcome) }
        if let stat, let text = WorkDiffStat.spokenText(added: stat.added, removed: stat.removed) {
            details.append(text)
        }
        return details
    }

    private func toggleExpanded() {
        if usesDetailSheet {
            let wording = WorkToolWording(call)
            detailSheet = ToolCallSheetSelection(
                title: Self.sheetTitle(wording), calls: [call])
            return
        }
        withAnimation(Motion.disclosure.resolved(reduceMotion: reduceMotion)) {
            userExpanded = !isExpanded
        }
    }

    /// The sheet's title echoes the row: the verb and its target, as the line reads it.
    private static func sheetTitle(_ wording: WorkToolWording) -> String {
        [wording.verb, wording.target].compactMap { $0 }.joined(separator: " ")
    }
}
#endif
