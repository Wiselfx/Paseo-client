#if canImport(UIKit)
import CoreGraphics

/// The numbers the rich cards share that are not general enough for `Metrics` (which the
/// design-system packets own): the media row's reserved floor, the YouTube strip's text block,
/// the source preview's line cap and the map snapshot's timeout.
enum RichMetrics {
    /// The leading well and row floor for a media row (DESIGN.md §10): the same 44 pt box in
    /// every state, so a thumbnail or title arriving never changes the row's height.
    static let mediaWellSize: CGFloat = Metrics.hitSize
    /// The YouTube title strip's reserved block: a callout line plus the 2 pt gap plus a
    /// caption line. Reserved on the first frame, so oEmbed landing never grows the card.
    static let youTubeTextBlockMinHeight: CGFloat = 38
    /// The YouTube title's reserved first line: only a second title line may add height.
    static let youTubeTitleLineMinHeight: CGFloat = 20
    /// The source preview's line cap: minified SVG or HTML can be hundreds of kilobytes on one
    /// line, and laying out hundreds of kilobytes of it on the main actor hitches the toggle.
    static let sourceRenderLineLimit = 400
    /// The source preview's character cap, for the minified one-line case the line cap misses.
    static let sourceRenderCharacterLimit = 24_000
    /// The map snapshot's timeout: WebKit answers in milliseconds; 20 s is failure.
    static let mapSnapshotTimeout: Duration = .seconds(20)
}
#endif
