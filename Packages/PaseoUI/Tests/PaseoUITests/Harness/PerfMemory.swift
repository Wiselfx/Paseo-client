import Darwin
import Foundation

/// The process footprint the simulator actually holds (`TASK_VM_INFO.phys_footprint`), the same
/// number Xcode's memory gauge shows. Device and simulator differ; every report says which ran.
enum PerfMemory {
    static func footprintBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<task_vm_info_data_t>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(
                    mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return info.phys_footprint
    }

    static func megabytes(_ bytes: UInt64) -> Double {
        Double(bytes) / (1024 * 1024)
    }
}

/// Samples the footprint on a background thread while a journey runs, so the report can carry a
/// peak rather than the value at the end (allocations that are freed before the stop still matter).
final class PerfMemoryProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var peakStorage: UInt64 = 0
    private var startStorage: UInt64 = 0
    private var task: Task<Void, Never>?
    private let interval: Duration

    init(interval: Duration = .milliseconds(50)) {
        self.interval = interval
    }

    /// The footprint when the probe started; `stop() - startMB` is the journey's own growth.
    var startMB: Double {
        lock.withLock { PerfMemory.megabytes(startStorage) }
    }

    func start() {
        let now = PerfMemory.footprintBytes()
        lock.lock()
        peakStorage = now
        startStorage = now
        lock.unlock()
        task?.cancel()
        task = Task.detached(priority: .utility) { [weak self] in
            guard let self else { return }
            while !Task.isCancelled {
                let value = PerfMemory.footprintBytes()
                self.lock.withLock {
                    if value > self.peakStorage { self.peakStorage = value }
                }
                try? await Task.sleep(for: self.interval)
            }
        }
    }

    /// Stops sampling and returns the peak footprint in megabytes.
    func stop() -> Double {
        task?.cancel()
        task = nil
        let value = PerfMemory.footprintBytes()
        lock.lock()
        if value > peakStorage { peakStorage = value }
        let peak = peakStorage
        lock.unlock()
        return PerfMemory.megabytes(peak)
    }
}
