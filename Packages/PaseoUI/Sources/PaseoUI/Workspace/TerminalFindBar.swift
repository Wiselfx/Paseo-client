#if canImport(UIKit)
import SwiftUI
import UIKit

/// The find bar over a terminal: a literal, case-insensitive search field, a live match counter,
/// up/down chevrons and close. It mirrors upstream's `PaneFind` surface for the terminal pane
/// (`packages/app/src/terminal/find/index.tsx`); the terminal offers no replace row.
struct TerminalFindBar: View {
    @Bindable var model: TerminalFindModel
    @FocusState private var focused: Bool
    /// Set when an open request asks for the query to be selected, so the first keystroke replaces
    /// it the way upstream's `selectTextOnFocus` does.
    @State private var selectQueryOnFocus = false

    /// Upstream's `paneFind.noMatches` / `paneFind.total` / `paneFind.position`.
    private var status: String {
        guard !model.query.isEmpty else { return "" }
        if model.total == 0 { return "No matches" }
        let count = "\(model.total)\(model.limited ? "+" : "")"
        return model.index > 0 ? "\(model.index) of \(count)" : "\(count) matches"
    }

    var body: some View {
        HStack(spacing: Space.sm) {
            TextField("Find in pane", text: $model.query)
                .focused($focused)
                .font(.paseo(.callout))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                .onSubmit { model.step(forward: true) }
                .onKeyPress(.escape) {
                    model.close()
                    return .handled
                }
                // Return steps forward; ⇧Return steps back, as in upstream's `PaneFind`.
                .onKeyPress(.return, phases: .down) { press in
                    model.step(forward: !press.modifiers.contains(.shift))
                    return .handled
                }
                // Command+F while the field already holds focus: the press never reaches the
                // terminal, so reselect the query here (upstream's `PaneFind` handles its own
                // find shortcut the same way).
                .onKeyPress(KeyEquivalent("f"), phases: .down) { press in
                    guard press.modifiers == .command else { return .ignored }
                    model.open()
                    return .handled
                }
                .accessibilityLabel("Find in pane")
                .accessibilityIdentifier("terminal.find.query")
            if !status.isEmpty {
                Text(status)
                    .font(.paseo(.codeCaption))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .accessibilityLabel(status)
                    .accessibilityIdentifier("terminal.find.status")
            }
            FindStepButton(symbol: "chevron.up", label: "Previous match", enabled: model.canNavigate) {
                model.step(forward: false)
            }
            FindStepButton(symbol: "chevron.down", label: "Next match", enabled: model.canNavigate) {
                model.step(forward: true)
            }
            Button("Close Find", systemImage: "xmark", action: model.close)
                .labelStyle(.iconOnly)
                .font(.glyph(.regular, weight: .semibold))
                .foregroundStyle(Palette.ink)
                .frame(width: 30, height: 30)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
                .buttonStyle(.plain)
                .accessibilityIdentifier("terminal.find.close")
        }
        .padding(.horizontal, Space.md)
        .padding(.vertical, Space.xs)
        .frame(minHeight: 44)
        .background(Palette.chip, in: .rect(cornerRadius: Radius.sm))
        .accessibilityIdentifier("terminal.find.bar")
        .onAppear {
            selectQueryOnFocus = true
            focused = true
        }
        .onChange(of: model.focusRequest) { _, _ in
            if focused {
                selectQuery()
            } else {
                selectQueryOnFocus = true
                focused = true
            }
        }
        .onChange(of: focused) { _, isFocused in
            guard isFocused, selectQueryOnFocus else { return }
            selectQueryOnFocus = false
            selectQuery()
        }
        .onChange(of: model.focusDismissRequest) { _, _ in
            focused = false
        }
        // Typing searches as it goes (upstream's `incremental` find); `search` only writes back
        // when the text came from elsewhere, so this cannot loop.
        .onChange(of: model.query) { _, text in
            model.search(text)
        }
        // Upstream marks the counter as a polite live region (`role="status"`), so VoiceOver
        // hears the new count without moving focus off the field.
        .onChange(of: status) { _, newStatus in
            guard !newStatus.isEmpty else { return }
            AccessibilityNotification.Announcement(newStatus).post()
        }
    }

    /// Selects the whole query so the first keystroke replaces it. The field is the first
    /// responder by the time focus changes, and `selectAll:` travels the responder chain to it.
    @MainActor
    private func selectQuery() {
        guard !model.query.isEmpty else { return }
        UIApplication.shared.sendAction(
            #selector(UIResponder.selectAll(_:)), to: nil, from: nil, for: nil)
    }
}
#endif
