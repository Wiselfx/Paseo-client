#if canImport(UIKit)
import CoreGraphics

/// The track strip's one shared number. A pill is 36 pt tall, plus 2 × `Space.xs` = a 44 pt hit
/// area; the subagent pill and the background-work Stop button draw the same pill.
enum ComposerTrackMetrics {
    static let pillHeight: CGFloat = 36
}
#endif
