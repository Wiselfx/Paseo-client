#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → About → Help & support: upstream's help menu, including the hardware-keyboard
/// shortcuts reference (`KeyboardShortcutsSheet`), with Run diagnostics pushing the Diagnostics
/// page (audit C #10: Help → Diagnostics nests).
struct HelpPage: View {
    let session: HostSession

    @Environment(\.openURL) private var openURL
    @State private var showShortcuts = false
    @State private var showsWhatsNew = false

    private static let githubIssueURL = "https://github.com/getpaseo/paseo/issues/new"
    private static let githubRepoURL = "https://github.com/getpaseo/paseo"
    private static let sponsorURL = "https://github.com/sponsors/boudra"
    private static let discordURL = "https://discord.gg/jz8T2uahpH"

    var body: some View {
        PageList {
            Section {
                PageLink(SettingsRoute.diagnostics, title: "Run diagnostics", systemImage: "stethoscope")
                    .accessibilityIdentifier("help.diagnostics")
                ListRow(title: "Keyboard shortcuts", systemImage: "keyboard", action: {
                    showShortcuts = true
                })
                .panelRow()
                .accessibilityIdentifier("help.shortcuts")
                ListRow(
                    title: "What's new", systemImage: "gift", accessory: .chevron,
                    action: { showsWhatsNew = true }
                )
                .panelRow()
                .accessibilityIdentifier("help.whatsNew")
            } header: {
                Text("Help")
            }
            Section {
                linkRow("Discord", systemImage: "bubble.left.and.bubble.right", url: Self.discordURL)
                    .accessibilityIdentifier("help.discord")
                linkRow("Create GitHub issue", systemImage: "ladybug", url: Self.githubIssueURL)
                    .accessibilityIdentifier("help.github")
            } header: {
                Text("Report an issue")
            }
            Section {
                linkRow("Star on GitHub", systemImage: "star", url: Self.githubRepoURL)
                    .accessibilityIdentifier("help.star")
                linkRow("Sponsor", systemImage: "heart", url: Self.sponsorURL)
                    .accessibilityIdentifier("help.sponsor")
            } header: {
                Text("Community")
            } footer: {
                if let hostVersion = session.serverInfo?.version {
                    Text("\(appVersion) · Host \(hostVersion)")
                } else {
                    Text(appVersion)
                }
            }
        }
        .inlinePageTitle("Help & support")
        .sheet(isPresented: $showShortcuts) {
            KeyboardShortcutsSheet()
        }
        .sheet(isPresented: $showsWhatsNew) { WhatsNewSheet() }
    }

    private func linkRow(_ title: String, systemImage: String, url: String) -> some View {
        ListRow(title: title, systemImage: systemImage, action: {
            if let target = URL(string: url) { openURL(target) }
        })
        .panelRow()
    }

    private var appVersion: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        return short.map { "Paseo \($0)" } ?? "Paseo"
    }
}
#endif
