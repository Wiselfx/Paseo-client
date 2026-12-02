#if canImport(UIKit)
import SwiftUI

/// Which view draws a prose run that holds a link among other text.
///
/// Production keeps `.automatic`: a `UITextView` path whose text-item menu can name the pressed
/// link (CH30). The transcript harness sets `.text` on the same fixture to measure the old SwiftUI
/// `Text` path against it, so a performance change in this choice has numbers rather than a guess.
/// The value changes nothing in the app, which never sets `.text`.
enum ProseLinkRenderer: Equatable {
    case automatic
    case text
}

extension EnvironmentValues {
    @Entry var proseLinkRenderer: ProseLinkRenderer = .automatic
}
#endif
