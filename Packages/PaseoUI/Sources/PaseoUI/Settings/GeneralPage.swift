#if canImport(UIKit)
import PaseoStore
import SwiftUI

/// Settings → General: appearance, fonts, content width, syntax, your name, feedback,
/// notifications and chat display. Almost everything here is `@AppStorage`, so there is nothing to
/// refresh (PLAN §RE); only the plugin mute list reads the host's installed plugins. Each section
/// owns only the keys it reads, so changing one setting re-evaluates one section.
struct GeneralPage: View {
    let session: HostSession

    var body: some View {
        PageList {
            GeneralAppearanceSection()
            FontSettingsSection()
            ContentWidthSection()
            GeneralSyntaxSection()
            GeneralYouSection()
            GeneralFeedbackSection()
            GeneralNotificationsSection()
            PluginNotificationsSection(session: session)
            GeneralPermissionsSection()
            GeneralPrivacySection()
            GeneralChatSection()
        }
        .inlinePageTitle("General")
    }
}
#endif
