#if canImport(UIKit)
import PaseoStore
import SwiftUI

extension EnvironmentValues {
    /// Every connected daemon, injected by the app. Nil outside the app (previews, tests), where
    /// the All-hosts surfaces render nothing and the single-host shell is unchanged.
    @Entry public var hostFleet: HostFleet? = nil
}
#endif
