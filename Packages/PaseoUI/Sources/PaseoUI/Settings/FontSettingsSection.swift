#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// General → Fonts: interface size, content size, code font family and code size.
///
/// Upstream's Fonts group has an interface font family row, an interface size row, a content
/// size row, a code font row and a code size row (`appearance-section.tsx`). The interface font
/// family row is `!isNative`, so a phone does not show it. Content and code size already exist
/// here as `ClaudeTextScale` steps; this adds the native-relevant interface size and code font.
///
/// Each row owns only the keys it reads, so changing one setting re-evaluates one row. Interface
/// size and Code font also publish through `AppearanceSettingsStore`, which is how mounted views
/// that draw a `.paseo` font observe the change.
struct FontSettingsSection: View {
    @AppStorage(ClaudeTextScale.contentStorageKey) private var contentTextSize =
        ClaudeTextScale.Content.medium.rawValue
    @AppStorage(ClaudeTextScale.codeStorageKey) private var codeFontSize =
        ClaudeTextScale.Code.medium.rawValue
    @AppStorage(ClaudeInterfaceSize.storageKey) private var interfaceSize =
        ClaudeInterfaceSize.defaultSize
    @AppStorage(ClaudeCodeFont.storageKey) private var codeFontFamily = ""

    /// Drafts commit on submit or when the field loses focus, like upstream's fields; the stored
    /// value stays the source of truth and resyncs the field if it changes elsewhere.
    @State private var interfaceSizeDraft = ClaudeInterfaceSize.current()
    @State private var codeFontDraft = ClaudeCodeFont.current()
    @FocusState private var interfaceSizeFocused: Bool
    @FocusState private var codeFontFocused: Bool

    var body: some View {
        Section {
            interfaceSizeRow
            contentSizeRow
            codeFontRow
            codeSizeRow
        } header: {
            Text("Fonts")
        } footer: {
            Text(
                "Content size scales prose and headings on top of Dynamic Type; code size scales code blocks, diffs and tool output. Applies live."
            )
        }
        // The interface-size field uses a number pad, which has no Return key; this gives the
        // keyboard one visible way out.
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") {
                    interfaceSizeFocused = false
                    codeFontFocused = false
                }
            }
        }
    }

    // MARK: Rows

    /// Upstream `FontSizeRow` / `settings.appearance.fonts.interfaceSize`: 10...21 px, default 15.
    private var interfaceSizeRow: some View {
        HStack(spacing: Space.md) {
            rowLabels(
                title: "Interface size",
                hint: "Used for navigation, controls, and labels")
            Spacer(minLength: Space.sm)
            HStack(spacing: Space.xs) {
                TextField("Interface size", value: $interfaceSizeDraft, format: .number)
                    .font(.paseo(.body))
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 56)
                    .focused($interfaceSizeFocused)
                    .onSubmit(commitInterfaceSize)
                    .accessibilityLabel("Interface font size")
                    .accessibilityIdentifier("settings.fonts.interfaceSize")
                Text("px")
                    .font(.paseo(.body))
                    .foregroundStyle(Palette.secondaryInk)
            }
        }
        .padding(.horizontal, Space.lg)
        .frame(minHeight: 52)
        .panelRow()
        .onChange(of: interfaceSizeFocused) { _, focused in
            if !focused { commitInterfaceSize() }
        }
        .onChange(of: interfaceSize) { _, size in
            interfaceSizeDraft = size
            AppearanceSettingsStore.refreshInterfaceScaleFromDefaults()
        }
    }

    private var contentSizeRow: some View {
        SettingsMenuRow("Content size", value: contentTextSize) {
            Picker("Content size", selection: $contentTextSize) {
                ForEach(ClaudeTextScale.Content.allCases, id: \.rawValue) { option in
                    Text(option.rawValue).tag(option.rawValue)
                }
            }
            .pickerStyle(.inline)
        }
        .accessibilityIdentifier("settings.fonts.content")
        .paseoFeedback(.selection, trigger: contentTextSize)
    }

    /// Upstream `FontFamilyRow` / `settings.appearance.fonts.codeFont`: empty means system default.
    private var codeFontRow: some View {
        HStack(spacing: Space.md) {
            rowLabels(
                title: "Code font",
                hint:
                    "Used in code, diffs, and the terminal output. Leave empty for the system default"
            )
            Spacer(minLength: Space.sm)
            TextField("System default", text: $codeFontDraft)
                .font(.paseo(.body))
                .multilineTextAlignment(.trailing)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .frame(minWidth: 110, maxWidth: 170)
                .focused($codeFontFocused)
                .onSubmit(commitCodeFont)
                .accessibilityLabel("Code font family")
                .accessibilityIdentifier("settings.fonts.codeFamily")
        }
        .padding(.horizontal, Space.lg)
        .frame(minHeight: 52)
        .panelRow()
        .onChange(of: codeFontFocused) { _, focused in
            if !focused { commitCodeFont() }
        }
        .onChange(of: codeFontFamily) { _, family in
            codeFontDraft = ClaudeCodeFont.sanitized(family) ?? ""
            AppearanceSettingsStore.refreshCodeFontFamilyFromDefaults()
        }
    }

    private var codeSizeRow: some View {
        SettingsMenuRow("Code size", value: codeFontSize) {
            Picker("Code size", selection: $codeFontSize) {
                ForEach(ClaudeTextScale.Code.allCases, id: \.rawValue) { option in
                    Text(option.rawValue).tag(option.rawValue)
                }
            }
            .pickerStyle(.inline)
        }
        .accessibilityIdentifier("settings.fonts.code")
        .paseoFeedback(.selection, trigger: codeFontSize)
    }

    // MARK: Helpers

    private func rowLabels(title: String, hint: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.paseo(.body))
                .foregroundStyle(Palette.ink)
            Text(hint)
                .font(.paseo(.footnote))
                .foregroundStyle(Palette.secondaryInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func commitInterfaceSize() {
        let clamped = ClaudeInterfaceSize.clamp(interfaceSizeDraft)
        interfaceSizeDraft = clamped
        if clamped != interfaceSize { interfaceSize = clamped }
        // Also refresh when the value did not change: the store may not have seen an edit that
        // ended on the committed value.
        AppearanceSettingsStore.refreshInterfaceScaleFromDefaults()
    }

    private func commitCodeFont() {
        guard let sanitized = ClaudeCodeFont.sanitized(codeFontDraft) else {
            // Rejected at the boundary: the field restores the committed value (upstream).
            codeFontDraft = ClaudeCodeFont.current()
            return
        }
        codeFontDraft = sanitized
        if sanitized != codeFontFamily { codeFontFamily = sanitized }
        AppearanceSettingsStore.refreshCodeFontFamilyFromDefaults()
    }
}
#endif
