#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// General → Layout: content width.
///
/// Upstream's `ContentWidthRow` (`appearance-section.tsx`, `settings.appearance.layout`) is a
/// segmented Default / Wide / Full control whose hint names a committed custom width. The stored
/// value can also be a numeric px width (legacy, 600...4000); a custom field makes that state
/// reachable so the setting matches the row's full domain. The value is applied to the transcript
/// column, the composer and Markdown previews through `ClaudeContentWidth.maxWidth`.
struct ContentWidthSection: View {
    @AppStorage(ClaudeContentWidth.storageKey) private var contentWidthRaw =
        ClaudeContentWidth.defaultRaw

    @State private var customWidthDraft = ""
    @FocusState private var customWidthFocused: Bool

    var body: some View {
        Section {
            presetRow
            customWidthRow
        } header: {
            Text("Layout")
        } footer: {
            Text("Width of chat, composer, and Markdown previews.")
        }
    }

    // MARK: Rows

    /// The preset control's selection: a preset's raw value, or nil with a custom numeric width.
    /// Only a preset tap writes; the custom field owns numeric values.
    private var presetSelection: Binding<String?> {
        Binding(
            get: { ClaudeContentWidth.Preset(rawValue: contentWidthRaw)?.rawValue },
            set: { newValue in
                guard let newValue else { return }
                contentWidthRaw = newValue
            })
    }

    private var presetRow: some View {
        HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Content width")
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                Text(ClaudeContentWidth.hint(contentWidthRaw))
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.sm)
            // Optional selection: with a numeric custom width no preset matches, so the control
            // shows no selection instead of logging an invalid one (upstream passes `null`).
            Picker("Content width", selection: presetSelection) {
                ForEach(ClaudeContentWidth.Preset.allCases, id: \.rawValue) { preset in
                    Text(preset.label).tag(Optional(preset.rawValue))
                }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 172)
            .paseoFeedback(.selection, trigger: contentWidthRaw)
            .accessibilityIdentifier("settings.contentWidth.preset")
        }
        .padding(.horizontal, Space.lg)
        .frame(minHeight: 52)
        .panelRow()
    }

    private var customWidthRow: some View {
        HStack(spacing: Space.md) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Custom width")
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.ink)
                Text("Enter 600 to 4000 to use a custom column")
                    .font(.paseo(.footnote))
                    .foregroundStyle(Palette.secondaryInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: Space.sm)
            HStack(spacing: Space.xs) {
                TextField("Default", text: $customWidthDraft)
                    .font(.paseo(.body))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 64)
                    .focused($customWidthFocused)
                    .onSubmit(commitCustomWidth)
                    .accessibilityLabel("Custom content width")
                    .accessibilityIdentifier("settings.contentWidth.custom")
                Text("px")
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.secondaryInk)
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(minHeight: 52)
        .panelRow()
        .onChange(of: customWidthFocused) { _, focused in
            if !focused { commitCustomWidth() }
        }
        .onChange(of: contentWidthRaw, initial: true) { _, raw in
            customWidthDraft = ClaudeContentWidth.customWidth(raw).map { String($0) } ?? ""
        }
    }

    // MARK: Commit

    /// Commits a typed width on submit or blur, clamped like the stored schema. An empty field
    /// clears the custom width back to the default preset.
    private func commitCustomWidth() {
        let trimmed = customWidthDraft.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            customWidthDraft = ""
            contentWidthRaw = ClaudeContentWidth.defaultRaw
            return
        }
        let width =
            Int(trimmed).map(ClaudeContentWidth.clampCustom) ?? ClaudeContentWidth.minimumCustom
        customWidthDraft = String(width)
        contentWidthRaw = String(width)
    }
}
#endif
