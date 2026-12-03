import SwiftUI

extension EnvironmentValues {
    /// Height of chrome floating over the bottom of the terminal (the scripts strip). Floating
    /// controls such as jump-to-latest sit above it; the grid size never changes.
    @Entry var terminalBottomInset: CGFloat = 0
}
