import Foundation
import QuartzCore

/// Counts the frames the terminal presents. `TerminalView.onFramePresented` is a process-wide
/// hook that may run on a Metal thread, so the count is guarded.
final class HarnessFrameCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var times: [CFTimeInterval] = []

    func record() {
        let now = CACurrentMediaTime()
        lock.lock()
        times.append(now)
        lock.unlock()
    }

    func reset() {
        lock.lock()
        times.removeAll()
        lock.unlock()
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return times.count
    }

    var snapshot: [CFTimeInterval] {
        lock.lock()
        defer { lock.unlock() }
        return times
    }
}
