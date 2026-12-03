#if canImport(UIKit)
import SwiftUI

/// One state line inside the connected-clients card. A failed load carries a Retry action, so the
/// card can never be stuck on an error with no way out.
struct ConnectedClientsStateRow: View {
    let title: String
    var subtitle: String? = nil
    var retry: (() -> Void)? = nil

    var body: some View {
        ListRow(
            title: title,
            subtitle: subtitle,
            accessory: retry == nil ? .none : .value("Try again"),
            action: retry)
            .panelRow()
    }
}
#endif
