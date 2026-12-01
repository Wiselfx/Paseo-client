import Foundation

/// Which composer entrance a knot session plays. Both share one geometry and one clock family;
/// only the timeline differs (voice writes the mark first, dictation blooms it).
public enum ComposerKnotKind: Sendable, Equatable {
    case voice
    case dictation
}
