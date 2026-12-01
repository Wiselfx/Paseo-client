import Observation

/// Which of the harness stage's terminals is on screen.
@MainActor @Observable
final class HarnessStageSelection {
    var selected: String

    init(selected: String) { self.selected = selected }
}
