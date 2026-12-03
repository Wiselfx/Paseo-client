#if canImport(UIKit)
import Foundation
import SwiftUI
import UIKit
import PaseoStore

/// One changed file's diff: pinned hunk headers, line numbers, monospaced lines, and added and
/// removed rows tinted with the shared diff palette. It renders the unified layout or, when the
/// side-by-side preference is on, paired old/new columns (upstream's `workspace.git.diff.split`).
///
/// The model is built once per `DiffKey` in `@State`; rows are values (they never re-read the
/// model), so rendering is linear even for a large diff.
struct WorkspaceChangesDiffView: View {
    let file: ParsedDiffFile
    let extras: WorkspaceGitExtras
    /// Commit diffs can't be discarded; hide the destructive affordance there.
    var allowsDiscard = true
    /// Review-comment scope (ignored when nil — the page passes it for the workspace's diff).
    var workspaceId: String? = nil
    /// `uncommitted` | `base` for the review draft scope key.
    var mode = "uncommitted"
    /// The base ref the scope key names when mode == "base".
    var baseRef: String? = nil
    /// Every changed file of the diff this screen belongs to, for "Jump to file". Empty on commit
    /// diffs, which load one file's diff at a time, so no picker is offered there.
    var files: [ParsedDiffFile] = []

    @Environment(\.dismiss) private var dismiss
    @Environment(\.toast) private var toast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The diff's widths are measured at this size and rebuilt when either scale changes.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.codeSizeStep) private var codeSizeStep

    @State private var confirmDiscard = false
    @State private var discardError: String?
    @AppStorage(PaseoSettingsKeys.diffHideWhitespace) private var hideWhitespace = false
    @AppStorage(PaseoSettingsKeys.diffWrapLongLines) private var wrapLongLines = false
    @AppStorage(PaseoSettingsKeys.diffCollapseAllHunks) private var collapseAllHunks = false
    @AppStorage(PaseoSettingsKeys.diffSplitLayout) private var splitLayout = false
    /// Settings → General → Fonts → Code font: the build measures this face's advance width.
    @AppStorage(ClaudeCodeFont.storageKey) private var storedCodeFont = ""
    @State private var expandedHunks: Set<Int> = []
    @State private var collapsedHunks: Set<Int> = []
    /// Hunks over 400 lines start collapsed to 40; these are the ones the reader expanded.
    @State private var expandedLongHunks: Set<Int> = []
    /// The built rows, once per input. Nothing in `body` parses the diff.
    @State private var render: DiffRender?
    /// Line-range selection (anchor first, then the end tap).
    @State private var selectionAnchor: LineAnchor?
    @State private var selectionEnd: LineAnchor?
    /// The open comment sheet: a new comment for an anchor, or an existing draft being edited.
    @State private var commentTarget: CommentSheetTarget?
    @State private var showFilePicker = false
    /// The file "Jump to file" switched to, shown in place so the screen never leaves the Changes
    /// flow. Nil shows the file this screen was pushed for.
    @State private var shownFile: ParsedDiffFile?

    /// The file the screen is showing: the jumped-to file, or the one it was opened for.
    private var activeFile: ParsedDiffFile { shownFile ?? file }

    // MARK: Review drafts

    /// Review drafts are only wired to workspace diffs; commit diffs pass no workspace id
    /// and get an inert page.
    private var reviewEnabled: Bool { workspaceId != nil }

    /// The draft scope for this file's diff. The workspace id is required; without it the
    /// drafting UI is inert but harmless (a single shared scope).
    private var reviewKey: WorkspaceReviewDraftKey {
        WorkspaceReviewDraftKey(
            workspaceId: workspaceId ?? "review-drafts-unknown-workspace",
            mode: mode, baseRef: baseRef ?? "", ignoreWhitespace: hideWhitespace)
    }

    /// The drafts anchored to this file, oldest first.
    private var fileDrafts: [WorkspaceReviewDraftComment] {
        WorkspaceReviewDrafts.shared.comments(for: reviewKey)
            .filter { $0.filePath == activeFile.path }
    }

    /// Grouped once per body evaluation instead of filtering every draft for every row.
    private var draftsByAnchor: [LineAnchor: [WorkspaceReviewDraftComment]] {
        guard reviewEnabled else { return [:] }
        return Dictionary(grouping: fileDrafts) {
            LineAnchor(side: $0.side, line: $0.endLine)
        }
    }

    private var selectionLineRange: (start: Int, end: Int)? {
        guard let anchor = selectionAnchor, let end = selectionEnd else { return nil }
        return (min(anchor.line, end.line), max(anchor.line, end.line))
    }

    private func isInSelectedRange(_ anchor: LineAnchor) -> Bool {
        guard let start = selectionAnchor, let range = selectionLineRange,
            anchor.side == start.side
        else { return false }
        return anchor.line >= range.start && anchor.line <= range.end
    }

    /// The snippet shown in the comment sheet: the target line's text, truncated.
    private func snippet(for anchor: LineAnchor) -> String? {
        guard let render else { return nil }
        switch render.layout {
        case .unified:
            for section in render.sections {
                if let row = section.rows.first(where: { $0.anchor == anchor }) { return row.text }
            }
        case .split:
            for section in render.splitSections {
                for row in section.rows {
                    if row.left?.anchor == anchor { return row.left?.text }
                    if row.right?.anchor == anchor { return row.right?.text }
                }
            }
        }
        return nil
    }

    /// The floating capsule while a line range is selected.
    @ViewBuilder private var selectionCapsule: some View {
        if reviewEnabled, let anchor = selectionAnchor, let range = selectionLineRange {
            DiffSelectionCapsule(count: range.end - range.start + 1) {
                commentTarget = .new(LineAnchor(side: anchor.side, line: range.end))
            } onClear: {
                clearSelection()
            }
            .padding(.trailing, Space.lg)
            .padding(.bottom, Space.md)
            .transition(reduceMotion ? .identity : .opacity)
            .animation(
                Motion.fade.resolved(reduceMotion: reduceMotion), value: selectionAnchor != nil)
        }
    }

    private func clearSelection() {
        selectionAnchor = nil
        selectionEnd = nil
    }

    private func handle(_ action: DiffLineAction, at anchor: LineAnchor?) {
        switch action {
        case .tap:
            handleRowTap(anchor)
        case .comment:
            if let anchor { commentTarget = .new(anchor) }
        case .startSelection:
            selectionAnchor = anchor
            selectionEnd = nil
        case .extendSelection:
            Haptics.selection()
            if let anchor, anchor.side == selectionAnchor?.side { selectionEnd = anchor }
        case .clearSelection:
            clearSelection()
        }
    }

    private func handleRowTap(_ anchor: LineAnchor?) {
        guard reviewEnabled, let anchor, selectionAnchor != nil else { return }
        // Tapping a line on the other side of the selection is a no-op, not a failure to buzz.
        guard anchor.side == selectionAnchor?.side else { return }
        selectionEnd = anchor
        Haptics.selection()
    }

    init(
        file: ParsedDiffFile, extras: WorkspaceGitExtras, allowsDiscard: Bool = true,
        workspaceId: String? = nil, mode: String = "uncommitted", baseRef: String? = nil,
        files: [ParsedDiffFile] = []
    ) {
        self.file = file
        self.extras = extras
        self.allowsDiscard = allowsDiscard
        self.workspaceId = workspaceId
        self.mode = mode
        self.baseRef = baseRef
        self.files = files
    }

    /// Jumping needs somewhere to jump to.
    private var showsJumpToFile: Bool { files.count > 1 }

    /// Switches this screen to another file's diff without leaving the Changes flow, the way
    /// upstream closes the file sheet and scrolls the combined diff to that file.
    private func chooseFile(_ chosen: ParsedDiffFile) {
        showFilePicker = false
        guard chosen.id != activeFile.id else { return }
        // The old rows belong to the old file; drop them so its lines never sit under the new
        // header while the new diff is built. Selection and folds were about those rows too.
        render = nil
        clearSelection()
        commentTarget = nil
        discardError = nil
        expandedHunks = []
        collapsedHunks = []
        expandedLongHunks = []
        shownFile = chosen
    }

    var body: some View {
        VStack(spacing: 0) {
            DiffPathHeader(file: activeFile)
            ClaudeDivider()
            if let discardError {
                InlineBanner(.failure, title: discardError)
                    .padding(.horizontal, Space.lg)
                    .padding(.vertical, Space.sm)
            }
            content(drafts: draftsByAnchor)
        }
        .background(Palette.panel)
        .foregroundStyle(Palette.ink)
        .overlay(alignment: .bottomTrailing) { selectionCapsule }
        .sheet(item: $commentTarget) { target in
            if reviewEnabled {
                reviewCommentSheet(target)
            }
        }
        .sheet(isPresented: $showFilePicker) {
            WorkspaceDiffFilePicker(files: files, selectedPath: activeFile.path) { chosen in
                chooseFile(chosen)
            }
        }
        .task(id: renderKey) {
            await build(renderKey)
        }
        .navigationTitle(URL(filePath: activeFile.path).lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsJumpToFile {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Jump to file", systemImage: "list.bullet.indent") {
                        showFilePicker = true
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                // Upstream's layout toggle (`changes-toggle-layout`): the columns icon while
                // unified, the justify icon while split.
                let label: String =
                    splitLayout ? "Switch to unified diff" : "Switch to side-by-side diff"
                let icon = splitLayout ? "text.justify" : "rectangle.split.2x1"
                Button(label, systemImage: icon) {
                    splitLayout.toggle()
                }
            }
            if allowsDiscard, extras.capabilities.supportsDiscardChanges {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(
                        "Discard changes to this file", systemImage: "trash", role: .destructive
                    ) {
                        confirmDiscard = true
                    }
                    .tint(Palette.failureInk)
                    .disabled(extras.isDiscarding)
                    // On the button, so the dialog animates out of it.
                    .confirmationDialog(
                        "Discard changes?",
                        isPresented: $confirmDiscard,
                        titleVisibility: .visible
                    ) {
                        Button("Discard changes", role: .destructive) { performDiscard() }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text(
                            "This removes all changes in \(activeFile.path). This cannot be undone."
                        )
                    }
                }
            }
        }
        .paseoFeedback(.selection, trigger: selectionAnchor) { _, new in new != nil }
        .paseoFeedback(.selection, trigger: splitLayout)
    }

    // MARK: Build

    /// Everything that changes the rendered rows. The file carries no revision, so a cheap
    /// content signature stands in for one. The text scale is part of the key: the built widths
    /// are measured from it, so a Dynamic Type or Code size change must rebuild them.
    private struct RenderKey: Hashable {
        let diffKey: DiffKey
        let dynamicTypeSize: DynamicTypeSize
        let codeSizeStep: Int
    }

    private var diffKey: DiffKey {
        let file = activeFile
        let signature = file.hunks
            .map { "\($0.oldStart):\($0.newStart):\($0.oldCount):\($0.newCount):\($0.lines.count)" }
            .joined(separator: ",")
        return DiffKey(
            path: file.path,
            signature: "\(file.additions)/\(file.deletions)/\(signature)",
            hideWhitespace: hideWhitespace,
            layout: splitLayout ? .split : .unified,
            codeFontFamily: ClaudeCodeFont.sanitized(storedCodeFont) ?? "")
    }

    private var renderKey: RenderKey {
        RenderKey(diffKey: diffKey, dynamicTypeSize: dynamicTypeSize, codeSizeStep: codeSizeStep)
    }

    private func build(_ key: RenderKey) async {
        let file = self.activeFile
        let hide = self.hideWhitespace
        let advances = Self.advances(
            dynamicTypeSize: key.dynamicTypeSize, codeSizeStep: key.codeSizeStep)
        let lineCount = file.hunks.reduce(0) { $0 + $1.lines.count }
        let built: DiffRender
        if lineCount > 500 {
            built = await DiffModel.renderOffMain(
                file: file, hideWhitespace: hide, unitWidth: advances.code,
                captionAdvance: advances.caption, layout: key.diffKey.layout)
        } else {
            built = DiffModel.render(
                file: file, hideWhitespace: hide, unitWidth: advances.code,
                captionAdvance: advances.caption, layout: key.diffKey.layout)
        }
        guard !Task.isCancelled, renderKey == key else { return }
        render = built
    }

    /// The mono advances for the `.code` and `.codeCaption` roles at the effective content size.
    /// Code text is absolute from Interface size but still scales with Dynamic Type; the container
    /// `.codeTypeScale()` shifts the size by the Code step. Measured once on the main actor
    /// (UIKit fonts never cross into the off-main build).
    private static func advances(
        dynamicTypeSize: DynamicTypeSize, codeSizeStep: Int
    ) -> (code: CGFloat, caption: CGFloat) {
        let category = uiContentSizeCategory(
            for: dynamicTypeSize.shifted(by: codeSizeStep))
        let traits = UITraitCollection(preferredContentSizeCategory: category)
        let family = ClaudeCodeFont.current()

        func advance(_ role: TextRole, relativeTo style: UIFont.TextStyle) -> CGFloat {
            let size = role.size
            let base: UIFont
            if !family.isEmpty, let custom = UIFont(name: family, size: size) {
                base = custom
            } else {
                base = UIFont.monospacedSystemFont(ofSize: size, weight: .regular)
            }
            let scaled = UIFontMetrics(forTextStyle: style)
                .scaledFont(for: base, compatibleWith: traits)
            return ("M" as NSString).size(withAttributes: [.font: scaled]).width
        }
        return (
            advance(.code, relativeTo: .footnote),
            advance(.codeCaption, relativeTo: .caption2)
        )
    }

    /// SwiftUI's `DynamicTypeSize` has no public `UIContentSizeCategory`; `UIFontMetrics` needs
    /// one. The ladder maps one-to-one from `.xSmall`/`.extraSmall` through the accessibility sizes.
    private static func uiContentSizeCategory(
        for size: DynamicTypeSize
    ) -> UIContentSizeCategory {
        switch size {
        case .xSmall: return .extraSmall
        case .small: return .small
        case .medium: return .medium
        case .large: return .large
        case .xLarge: return .extraLarge
        case .xxLarge: return .extraExtraLarge
        case .xxxLarge: return .extraExtraExtraLarge
        case .accessibility1: return .accessibilityMedium
        case .accessibility2: return .accessibilityLarge
        case .accessibility3: return .accessibilityExtraLarge
        case .accessibility4: return .accessibilityExtraExtraLarge
        case .accessibility5: return .accessibilityExtraExtraExtraLarge
        @unknown default: return .large
        }
    }

    // MARK: Review comment sheet

    @ViewBuilder private func reviewCommentSheet(_ target: CommentSheetTarget) -> some View {
        let existing: WorkspaceReviewDraftComment? = {
            if case .edit(let draft) = target { return draft }
            return nil
        }()
        let isEditing = existing != nil
        ReviewCommentSheet(
            title: isEditing ? "Edit review comment" : "Leave a comment",
            targetLabel: targetLabel(target),
            snippet: targetSnippet(target),
            initialBody: existing?.body ?? "",
            isEditing: isEditing,
            onSave: { body in saveComment(target, body: body) },
            onDelete: isEditing ? { deleteComment(target) } : nil,
            onCancel: { commentTarget = nil })
    }

    private func targetSnippet(_ target: CommentSheetTarget) -> String? {
        switch target {
        case .new(let anchor): snippet(for: anchor)
        case .edit(let draft): snippet(for: LineAnchor(side: draft.side, line: draft.endLine))
        }
    }

    private func targetLabel(_ target: CommentSheetTarget) -> String {
        let fileName = URL(filePath: activeFile.path).lastPathComponent
        switch target {
        case .new(let anchor):
            if let range = selectionLineRange, selectionAnchor?.side == anchor.side {
                return "\(fileName):L\(range.start)–\(range.end)"
            }
            return "\(fileName):L\(anchor.line)"
        case .edit(let draft):
            if draft.startLine == draft.endLine { return "\(fileName):L\(draft.startLine)" }
            return "\(fileName):L\(draft.startLine)–\(draft.endLine)"
        }
    }

    private func saveComment(_ target: CommentSheetTarget, body: String) {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        switch target {
        case .new(let anchor):
            if let range = selectionLineRange, selectionAnchor?.side == anchor.side {
                WorkspaceReviewDrafts.shared.add(
                    key: reviewKey, filePath: activeFile.path, side: anchor.side,
                    startLine: range.start, endLine: range.end, body: trimmed)
                selectionAnchor = nil
                selectionEnd = nil
            } else {
                WorkspaceReviewDrafts.shared.add(
                    key: reviewKey, filePath: activeFile.path, side: anchor.side,
                    startLine: anchor.line, endLine: anchor.line, body: trimmed)
            }
        case .edit(let draft):
            WorkspaceReviewDrafts.shared.updateBody(key: reviewKey, id: draft.id, body: trimmed)
        }
        Haptics.light()
        commentTarget = nil
    }

    private func deleteComment(_ target: CommentSheetTarget) {
        if case .edit(let draft) = target {
            deleteDraft(draft)
        }
        commentTarget = nil
    }

    /// One delete path for the card and the sheet: remove the typed comment, buzz once, and offer
    /// a 4 s undo that recreates it with the same fields. Restoring makes a new id, so an open
    /// editor for the deleted draft closes.
    private func deleteDraft(_ draft: WorkspaceReviewDraftComment) {
        guard WorkspaceReviewDrafts.shared.comments(for: reviewKey).contains(where: {
            $0.id == draft.id
        }) else { return }
        if case .edit(let editing)? = commentTarget, editing.id == draft.id {
            commentTarget = nil
        }
        WorkspaceReviewDrafts.shared.delete(key: reviewKey, id: draft.id)
        Haptics.light()
        toast?.show("Comment deleted", undo: {
            WorkspaceReviewDrafts.shared.add(
                key: reviewKey, filePath: draft.filePath, side: draft.side,
                startLine: draft.startLine, endLine: draft.endLine, body: draft.body)
        })
    }

    // MARK: Body

    @ViewBuilder private func content(drafts: [LineAnchor: [WorkspaceReviewDraftComment]]) -> some View {
        switch activeFile.status {
        case .binary:
            EmptyState(
                systemImage: "archivebox",
                title: "Binary file",
                message: "Binary files can't be shown as a diff.")
        case .tooLarge:
            EmptyState(
                systemImage: "doc.text",
                title: "File too large",
                message: "The diff for this file was omitted by the host.")
        default:
            if let render {
                if render.isEmpty {
                    EmptyState(
                        systemImage: "checkmark.circle",
                        title: "No textual changes",
                        message: "There's nothing to show for this file.")
                } else {
                    diffScroll(render: render, drafts: drafts)
                }
            } else {
                LoadingState()
            }
        }
    }

    private func isCollapsed(_ hunk: Int) -> Bool {
        if collapsedHunks.contains(hunk) { return true }
        if expandedHunks.contains(hunk) { return false }
        return collapseAllHunks
    }

    private func toggleHunk(_ hunk: Int) {
        if isCollapsed(hunk) {
            expandedHunks.insert(hunk)
            collapsedHunks.remove(hunk)
        } else {
            collapsedHunks.insert(hunk)
            expandedHunks.remove(hunk)
        }
    }

    /// Hunks over 400 lines start at their first 40.
    private func isLongCollapsed(hunk: Int, rowCount: Int) -> Bool {
        rowCount > 400 && !expandedLongHunks.contains(hunk)
    }

    private func visibleRows(_ section: DiffSection) -> [DiffModel.Row] {
        if isCollapsed(section.hunk) { return [] }
        if isLongCollapsed(hunk: section.hunk, rowCount: section.rows.count) {
            return Array(section.rows.prefix(40))
        }
        return section.rows
    }

    private func visibleSplitRows(_ section: DiffSplitSection) -> [DiffSplitRow] {
        if isCollapsed(section.hunk) { return [] }
        // Split rows are pairs; the long-hunk threshold and the "Show N more lines" label count
        // source lines, so a replacement pair contributes two, exactly like the unified layout.
        if isLongCollapsed(hunk: section.hunk, rowCount: section.sourceLineCount) {
            return section.prefix(sourceLines: 40)
        }
        return section.rows
    }

    // MARK: Scroll

    @ViewBuilder private func diffScroll(
        render: DiffRender, drafts: [LineAnchor: [WorkspaceReviewDraftComment]]
    ) -> some View {
        switch render.layout {
        case .unified:
            unifiedScroll(render: render, drafts: drafts)
        case .split:
            splitScroll(render: render, drafts: drafts)
        }
    }

    @ViewBuilder private func unifiedScroll(
        render: DiffRender, drafts: [LineAnchor: [WorkspaceReviewDraftComment]]
    ) -> some View {
        if wrapLongLines {
            ScrollView(.vertical) {
                stack(render: render, drafts: drafts)
            }
            .background(Palette.codeSurface)
            .codeTypeScale()
        } else {
            // One two-axis ScrollView around the stack. The ticket's nested alternative (a
            // horizontal ScrollView inside the vertical one) leaves the LazyVStack with a
            // horizontal scroll ancestor, which breaks vertical laziness and pinning. A single
            // ScrollView knows both viewport axes, so rows stay lazy, hunk headers pin, and every
            // row shares the same horizontal offset. `totalWidth` is set once on the stack.
            ScrollView([.vertical, .horizontal]) {
                stack(render: render, drafts: drafts)
                    .frame(width: render.totalWidth, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Palette.codeSurface)
            .codeTypeScale()
        }
    }

    @ViewBuilder private func splitScroll(
        render: DiffRender, drafts: [LineAnchor: [WorkspaceReviewDraftComment]]
    ) -> some View {
        if wrapLongLines {
            ScrollView(.vertical) {
                splitStack(render: render, drafts: drafts)
            }
            .background(Palette.codeSurface)
            .codeTypeScale()
        } else {
            // Same single two-axis ScrollView as unified: the two columns share one horizontal
            // offset, so a long line on either side scrolls both columns together.
            ScrollView([.vertical, .horizontal]) {
                splitStack(render: render, drafts: drafts)
                    .frame(width: render.totalWidth, alignment: .leading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .background(Palette.codeSurface)
            .codeTypeScale()
        }
    }

    private func stack(
        render: DiffRender, drafts: [LineAnchor: [WorkspaceReviewDraftComment]]
    ) -> some View {
        LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            ForEach(render.sections) { section in
                Section {
                    let rows = visibleRows(section)
                    ForEach(rows) { row in
                        // One shape per row: a line and its (possibly empty) draft comments.
                        VStack(spacing: 0) {
                            WorkspaceDiffLineRow(
                                row: row, gutterWidth: render.gutterWidth,
                                totalWidth: render.totalWidth, wrap: wrapLongLines,
                                isSelected: row.anchor.map(isInSelectedRange) ?? false,
                                reviewEnabled: reviewEnabled,
                                selectionActive: selectionAnchor != nil
                            ) { action in
                                handle(action, at: row.anchor)
                            }
                            .equatable()
                            ForEach(row.anchor.flatMap { drafts[$0] } ?? []) { draft in
                                DiffDraftCard(draft: draft) {
                                    commentTarget = .edit(draft)
                                } onDelete: {
                                    deleteDraft(draft)
                                }
                            }
                        }
                    }
                    if isLongCollapsed(hunk: section.hunk, rowCount: section.rows.count) {
                        DiffShowMoreRow(remaining: max(0, section.rows.count - 40)) {
                            expandedLongHunks.insert(section.hunk)
                        }
                    }
                } header: {
                    DiffHunkHeader(
                        text: section.header, hunk: section.hunk,
                        isCollapsed: isCollapsed(section.hunk)
                    ) {
                        toggleHunk(section.hunk)
                    }
                }
            }
        }
        .padding(.vertical, Space.sm)
    }

    private func splitStack(
        render: DiffRender, drafts: [LineAnchor: [WorkspaceReviewDraftComment]]
    ) -> some View {
        LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
            ForEach(render.splitSections) { section in
                Section {
                    let rows = visibleSplitRows(section)
                    ForEach(rows) { row in
                        // One shape per row: a pair and its (possibly empty) draft comments.
                        VStack(spacing: 0) {
                            WorkspaceDiffSplitRow(
                                row: row, gutterWidth: render.gutterWidth,
                                leftWidth: wrapLongLines ? nil : render.splitLeftWidth,
                                rightWidth: wrapLongLines ? nil : render.splitRightWidth,
                                wrap: wrapLongLines,
                                leftSelected: (row.left?.anchor).map(isInSelectedRange) ?? false,
                                rightSelected: (row.right?.anchor).map(isInSelectedRange) ?? false,
                                reviewEnabled: reviewEnabled,
                                selectionActive: selectionAnchor != nil
                            ) { action, anchor in
                                handle(action, at: anchor)
                            }
                            .equatable()
                            ForEach(splitDrafts(row, drafts)) { draft in
                                DiffDraftCard(draft: draft) {
                                    commentTarget = .edit(draft)
                                } onDelete: {
                                    deleteDraft(draft)
                                }
                            }
                        }
                    }
                    if isLongCollapsed(hunk: section.hunk, rowCount: section.sourceLineCount) {
                        let shownLines = section.prefix(sourceLines: 40)
                            .reduce(0) { $0 + $1.sourceLineCount }
                        DiffShowMoreRow(
                            remaining: max(0, section.sourceLineCount - shownLines)
                        ) {
                            expandedLongHunks.insert(section.hunk)
                        }
                    }
                } header: {
                    DiffHunkHeader(
                        text: section.header, hunk: section.hunk,
                        isCollapsed: isCollapsed(section.hunk)
                    ) {
                        toggleHunk(section.hunk)
                    }
                }
            }
        }
        .padding(.vertical, Space.sm)
    }

    /// The drafts anchored to either side of a split pair, oldest first. A context line has one
    /// anchor per side, so both are included.
    private func splitDrafts(
        _ row: DiffSplitRow, _ drafts: [LineAnchor: [WorkspaceReviewDraftComment]]
    ) -> [WorkspaceReviewDraftComment] {
        var result: [WorkspaceReviewDraftComment] = []
        if let anchor = row.left?.anchor {
            result += drafts[anchor] ?? []
        }
        if let anchor = row.right?.anchor, anchor != row.left?.anchor {
            result += drafts[anchor] ?? []
        }
        return result
    }

    private func performDiscard() {
        Task {
            let discarded = await extras.discard(paths: [activeFile.path])
            if discarded {
                Haptics.light()
                toast?.show("Discarded \(activeFile.path)")
                dismiss()
            } else {
                Haptics.failure()
                discardError = extras.actionError ?? "The discard failed."
            }
        }
    }
}
#endif
