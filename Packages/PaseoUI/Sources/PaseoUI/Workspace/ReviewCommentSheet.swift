#if canImport(UIKit)
import Foundation
import SwiftUI
import UIKit
import PaseoStore

/// The "Leave a comment" sheet: the target's quoted snippet, a multiline body, and the
/// chrome's Close / Comment (or Delete / Save when editing). Mirrors upstream's mobile comment
/// sheet; the toolbar owns the commit so the content stays a single readable column.
struct ReviewCommentSheet: View {
    let title: String
    let targetLabel: String
    let snippet: String?
    let initialBody: String
    let isEditing: Bool
    let onSave: (String) -> Void
    let onDelete: (() -> Void)?
    let onCancel: () -> Void

    @State private var text: String
    @FocusState private var focused: Bool

    init(
        title: String, targetLabel: String, snippet: String?, initialBody: String,
        isEditing: Bool, onSave: @escaping (String) -> Void, onDelete: (() -> Void)?,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.targetLabel = targetLabel
        self.snippet = snippet
        self.initialBody = initialBody
        self.isEditing = isEditing
        self.onSave = onSave
        self.onDelete = onDelete
        self.onCancel = onCancel
        _text = State(initialValue: initialBody)
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canSave: Bool { !trimmed.isEmpty }

    var body: some View {
        SheetScaffold(
            title, detents: .mediumLarge,
            confirm: SheetConfirm(isEditing ? "Save" : "Comment", isEnabled: canSave) {
                onSave(text)
            },
            onClose: onCancel
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(targetLabel)
                        .font(.paseo(.codeCaption))
                        .foregroundStyle(Palette.secondaryInk)
                    if let snippet, !snippet.isEmpty {
                        Text("> \(snippet.prefix(200))")
                            .font(.paseo(.codeCaption))
                            .foregroundStyle(Palette.secondaryInk)
                            .lineLimit(4)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Palette.quoteWash, in: .rect(cornerRadius: Radius.md))
                    }
                    TextField(
                        "Leave a comment", text: $text,
                        prompt: Text("Leave a comment").foregroundStyle(Palette.tertiaryInk),
                        axis: .vertical
                    )
                    .font(.paseo(.callout))
                    .foregroundStyle(Palette.ink)
                    .lineLimit(5...10)
                    .focused($focused)
                    .padding(Space.sm)
                    .background(Palette.chip, in: .rect(cornerRadius: Radius.md))
                    if let onDelete {
                        Button(action: onDelete) {
                            Text("Delete")
                                .font(.paseo(.callout, weight: .medium))
                                .foregroundStyle(Palette.failureInk)
                                .frame(minHeight: 44)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.paseoPress)
                        .accessibilityLabel("Delete comment")
                    }
                }
                .padding(.horizontal, Space.lg)
                .padding(.top, Space.xs)
            }
            .scrollIndicators(.hidden)
            // Only a real edit blocks the swipe-down and asks Discard; opening an existing
            // comment unchanged closes without a prompt.
            .sheetDirty(text != initialBody)
        }
        .task { focused = true }
    }
}
#endif
