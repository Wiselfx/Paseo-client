#if canImport(UIKit)
import Foundation

/// Thread-safe probe recorder for the composer-knot harness. In production nothing holds it;
/// only the harness assigns `ComposerKnotProbe.sink`.
final class KnotProbeSamples: @unchecked Sendable {
    static let shared = KnotProbeSamples()
    private let lock = NSLock()
    private var times: [TimeInterval] = []

    func append(_ time: TimeInterval) {
        lock.lock()
        times.append(time)
        lock.unlock()
    }

    func snapshot() -> [TimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return times
    }

    func reset() {
        lock.lock()
        times.removeAll()
        lock.unlock()
    }
}
#endif
