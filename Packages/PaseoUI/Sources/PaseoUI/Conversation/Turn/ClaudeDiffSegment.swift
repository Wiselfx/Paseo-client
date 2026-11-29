#if canImport(UIKit)
import Foundation

/// A run of one changed diff line. `changed` marks the words this edit replaced, which the reader
/// sees on a stronger tint of the line's own colour. Upstream: `DiffSegment` in
/// `packages/app/src/utils/tool-call-parsers.ts`.
struct ClaudeDiffSegment: Equatable, Sendable {
    var text: String
    var changed: Bool
}
#endif
