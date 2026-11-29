#if canImport(UIKit)
import SwiftUI

/// The hardware-keyboard cheat sheet (upstream `components/keyboard-shortcuts-dialog.tsx`):
/// every chord the shell and the composer bind, grouped the way the settings page groups them.
/// Labels follow upstream's `settings.shortcuts.help` strings.
struct KeyboardShortcutsSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetScaffold(
            "Shortcuts", detents: .mediumLarge,
            confirm: SheetConfirm("Done", action: { dismiss() })
        ) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.lg) {
                    section("General", rows: [
                        ("Search", "⌘K"),
                        ("Show keyboard shortcuts", "⇧⌘H"),
                    ])
                    section("Projects & Workspaces", rows: [
                        ("New workspace", "⌘N"),
                        ("Archive workspace", "⇧⌘⌫"),
                        ("Pin chat", "⇧⌘P"),
                    ])
                    section("Layout", rows: [
                        ("Show sidebar", "⌘\\"),
                        ("Show workspace", "⇧⌘\\"),
                    ])
                    section("Agent Input", rows: [
                        ("Focus message input", "⌘L"),
                        ("Toggle model picker", "⌘/"),
                        ("Cycle effort", "⇧⌘/"),
                        ("Cycle agent mode", "⇧⇥"),
                        ("Start/stop dictation", "⌘D"),
                        ("Toggle voice mode", "⇧⌘D"),
                        ("Interrupt agent", "Esc"),
                    ])
                }
                .padding(.vertical, Space.md)
            }
        }
    }

    /// One titled block of label/chord rows, using the settings page's group chrome.
    @ViewBuilder
    private func section(_ title: String, rows: [(String, String)]) -> some View {
        VStack(alignment: .leading, spacing: Space.sm) {
            SettingsSectionLabel(title: title, tucksIntoGroup: false)
            RowGroup {
                ForEach(rows.indices, id: \.self) { index in
                    if index > 0 { RowDivider() }
                    ListRow(
                        title: rows[index].0,
                        accessory: .value(rows[index].1))
                }
            }
        }
    }
}
#endif
