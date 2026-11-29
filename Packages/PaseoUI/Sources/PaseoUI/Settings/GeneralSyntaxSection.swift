#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// General → Syntax: the code-highlighting theme, chosen independently of the app theme, with
/// a live sample in the theme's own colors.
struct GeneralSyntaxSection: View {
    @AppStorage(ClaudeSyntaxTheme.storageKey) private var syntaxTheme =
        ClaudeSyntaxTheme.defaultValue.rawValue

    private var choice: ClaudeSyntaxTheme {
        ClaudeSyntaxTheme(rawValue: syntaxTheme) ?? .defaultValue
    }

    var body: some View {
        Section {
            SettingsMenuRow("Highlight theme", value: choice.label) {
                Picker("Highlight theme", selection: $syntaxTheme) {
                    ForEach(ClaudeSyntaxTheme.allCases, id: \.self) { option in
                        Text(option.label).tag(option.rawValue)
                    }
                }
                .pickerStyle(.inline)
            }
            .accessibilityIdentifier("settings.syntax.theme")
            .paseoFeedback(.selection, trigger: syntaxTheme)

            SyntaxThemePreview(theme: choice)
                .padding(Space.md)
                .panelRow()
        } header: {
            Text("Syntax highlighting")
        } footer: {
            Text(
                "Colors code blocks and file previews. The code frame keeps following the app theme."
            )
        }
    }
}
#endif
