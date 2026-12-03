#if canImport(UIKit)
import SwiftUI

/// The loader and status timings, in one place. Every other motion resolves through `Motion`
/// (`DesignSystem/Motion.swift`); this enum never holds a curve or a press timing.
enum ClaudeMotion {
    /// `--dsh-claude-period-hold` / status sweep.
    static let statusPeriod: Double = 1.5
    /// `--dsh-claude-duration-host-sweep-delay`: the band waits this long after the words appear.
    static let sweepDelay: Double = 0.3
    /// `--dsh-claude-ease-host-sweep`: `steps(48, end)`.
    static let sweepSteps: Int = 48
    /// `WORD_LOCK_MS`: a wording stands for at least a second.
    static let wordLock: Double = 1.0
    /// 10 s of silence before "No response yet".
    static let overtime: Double = 10
    /// `--dsh-claude-duration-rise`: the home greeting rising into place.
    static let rise: Double = 0.45
    /// `--dsh-claude-duration-stagger`: the second entrance starts this much later.
    static let stagger: Double = 0.07
    /// `--dsh-claude-distance-rise`.
    static let riseDistance: CGFloat = 12
    /// `--dsh-claude-blur-enter`.
    static let enterBlur: CGFloat = 3
}
#endif
