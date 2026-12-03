#if canImport(UIKit)
import PaseoStore
import SwiftUI
import UIKit

/// The in-conversation find bar (doc 08 / M7 §2): a search field, a live "3 of 12" counter, up/down
/// chevrons to step matches, and a close button. The bar itself is stateless;
/// `ChatFindBarView` / `ChatController` own the search session and the scroll target.
struct ClaudeFindBar: View {
    @Binding var query: String
    let isSearching: Bool
    /// Located messages, in timeline order; `currentIndex` is the one on screen.
    let resultCount: Int
    let currentIndex: Int
    let error: String?
    let onStep: (Int) -> Void
    let onCancel: () -> Void

    @FocusState.Binding var focused: Bool

    private var hasResults: Bool { resultCount > 0 }
    /// The status text, in upstream's words (`en.ts` `paneFind`: `searching`, `noMatches`, `position`).
    private var position: String {
        if hasResults { return "\(currentIndex + 1) of \(resultCount)" }
        if isSearching { return "Searching…" }
        return query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "No matches"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.regular))
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
            TextField("Search in conversation", text: $query)
                .focused($focused)
                .font(.paseo(.callout))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onKeyPress(.escape) {
                    onCancel()
                    return .handled
                }
                // Return steps forward; ⇧Return steps back.
                .onSubmit { onStep(1) }
                .onKeyPress(.return, phases: .down) { press in
                    onStep(press.modifiers.contains(.shift) ? -1 : 1)
                    return .handled
                }
                .accessibilityLabel("Search in conversation")
                .accessibilityIdentifier("find.query")
            if isSearching {
                ProgressView().controlSize(.mini)
            }
            if let error, !error.isEmpty {
                HStack(spacing: Space.xs) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.glyph(.small, weight: .semibold))
                        .foregroundStyle(Palette.failureInk)
                    Text(error)
                        .font(.paseo(.caption))
                        .foregroundStyle(Palette.failureInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: 180, alignment: .leading)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Search failed: \(error)")
                .layoutPriority(1)
            } else {
                Text(position)
                    .font(.paseo(.caption2))
                    .monospacedDigit()
                    .foregroundStyle(Palette.secondaryInk)
                    .lineLimit(1)
                    .accessibilityLabel(hasResults ? "Match \(currentIndex + 1) of \(resultCount)" : position)
            }
            // Stepping wraps around (upstream `chat-find/model.ts` `navigate`), so both are live
            // whenever there is a match.
            FindStepButton(symbol: "chevron.up", label: "Previous match", enabled: hasResults) {
                onStep(-1)
            }
            FindStepButton(symbol: "chevron.down", label: "Next match", enabled: hasResults) {
                onStep(1)
            }
            Button(action: onCancel) {
                Label("Close search", systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .font(.glyph(.regular, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 30, height: 30)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.paseoPress)
            .accessibilityIdentifier("find.close")
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .background(Palette.chip, in: .rect(cornerRadius: Radius.sm))
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .overlay(alignment: .bottom) { ClaudeDivider() }
        .accessibilityIdentifier("find.bar")
    }
}
#endif
