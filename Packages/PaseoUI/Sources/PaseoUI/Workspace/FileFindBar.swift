#if canImport(UIKit)
import SwiftUI

/// The in-file find bar (RC27): a query field, a live "3 of 12" position, previous/next
/// chevrons and a close button. The bar is stateless; `FileSourceCode` owns the model and the
/// scroll target. Upstream's web Find widget floats over the editor at the top, so this does
/// too, and the code view has to reveal the current match beneath it.
struct FileFindBar: View {
    let model: FileFindModel
    let onClose: () -> Void

    @FocusState.Binding var focused: Bool

    private var hasMatches: Bool { !model.matches.isEmpty }

    private var status: String {
        guard !model.query.isEmpty else { return "" }
        guard hasMatches else { return "No matches" }
        return "\(model.index + 1) of \(model.matches.count)\(model.limited ? "+" : "")"
    }

    var body: some View {
        @Bindable var bindable = model
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.glyph(.regular))
                .foregroundStyle(Palette.secondaryInk)
                .accessibilityHidden(true)
            TextField("Find in file", text: $bindable.query)
                .focused($focused)
                .font(.paseo(.callout))
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .onChange(of: model.query) { _, _ in model.applyQuery() }
                .onKeyPress(.escape) {
                    onClose()
                    return .handled
                }
                .onSubmit { model.next() }
                .onKeyPress(.return, phases: .down) { press in
                    if press.modifiers.contains(.shift) {
                        model.previous()
                    } else {
                        model.next()
                    }
                    return .handled
                }
                .accessibilityLabel("Find in file")
                .accessibilityIdentifier("fileFind.query")
            Text(status)
                .font(.paseo(.codeCaption))
                .monospacedDigit()
                .foregroundStyle(Palette.secondaryInk)
                .lineLimit(1)
                .accessibilityLabel(
                    hasMatches ? "Match \(model.index + 1) of \(model.matches.count)" : status)
            // Stepping wraps around, so both stay live whenever there is a match.
            FindStepButton(symbol: "chevron.up", label: "Previous match", enabled: hasMatches) {
                model.previous()
            }
            FindStepButton(symbol: "chevron.down", label: "Next match", enabled: hasMatches) {
                model.next()
            }
            Button(action: onClose) {
                Label("Close find", systemImage: "xmark")
                    .labelStyle(.iconOnly)
                    .font(.glyph(.regular, weight: .semibold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 30, height: 30)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("fileFind.close")
        }
        .padding(.horizontal, 10)
        .frame(minHeight: 44)
        .background(Palette.panel, in: .rect(cornerRadius: Radius.sm))
        .overlay {
            RoundedRectangle(cornerRadius: Radius.sm)
                .strokeBorder(Palette.tertiaryInk.opacity(0.2))
        }
        .padding(.horizontal, Space.md)
        .padding(.top, Space.xs)
        .accessibilityIdentifier("fileFind.bar")
    }
}
#endif
