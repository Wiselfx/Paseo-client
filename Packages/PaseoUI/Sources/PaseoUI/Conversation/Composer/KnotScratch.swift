#if canImport(UIKit)
import CoreGraphics
import Foundation
import PaseoStore

/// Per-view scratch: the two 257-point buffers the frame model writes into and the fixed level
/// rings the renderer reads. Created once by `ComposerKnot`; reused on every Canvas tick, so a
/// frame neither allocates its point arrays nor its level window.
final class KnotScratch: @unchecked Sendable {
    var points = [CGPoint](repeating: .zero, count: KnotGeometry.count)
    var stamp = [CGPoint](repeating: .zero, count: KnotGeometry.count)

    private var userLevels = [Float](repeating: 0, count: LiveWaveformBuffer.capacity)
    private var userTimes = [TimeInterval](repeating: 0, count: LiveWaveformBuffer.capacity)
    private var assistantLevels = [Float](repeating: 0, count: LiveWaveformBuffer.capacity)
    private var assistantTimes = [TimeInterval](repeating: 0, count: LiveWaveformBuffer.capacity)
    private var springValues = [Double](repeating: 0, count: LiveWaveformBuffer.capacity)

    /// The critically damped §7.3 response and the 0.055 s Catmull-Rom read, evaluated from the
    /// buffer's own 30 Hz samples. Pure, and cheap enough to run per frame (96 steps).
    func level(from buffer: LiveWaveformBuffer?, at t: Double) -> Double {
        guard let buffer else { return 0 }
        let count = buffer.copyLatest(into: &userLevels, times: &userTimes)
        return Self.spring(levels: &userLevels, times: &userTimes, count: count,
                           into: &springValues, at: t)
    }

    func assistantLevel(from buffer: LiveWaveformBuffer?, at t: Double) -> Double {
        guard let buffer else { return 0 }
        let count = buffer.copyLatest(into: &assistantLevels, times: &assistantTimes)
        return Self.spring(levels: &assistantLevels, times: &assistantTimes, count: count,
                           into: &springValues, at: t)
    }

    private static let omega = 2 * Double.pi * 1.7
    private static let readDelay = 0.055

    private static func spring(
        levels: inout [Float], times: inout [TimeInterval], count: Int,
        into values: inout [Double], at t: Double
    ) -> Double {
        guard count > 0 else { return 0 }
        let wn = omega
        var displacement = 0.0
        var velocity = 0.0
        var previous = times[0]
        for index in 0..<count {
            // Clamp a gap (backgrounding, a stopped stream): an explicit spring step over a
            // multi-second dt would overshoot catastrophically.
            let raw = index == 0 ? 1.0 / 30.0 : max(times[index] - previous, 1.0 / 120.0)
            let dt = min(raw, 0.1)
            let target = min(max(Double(levels[index]), 0), 1.1)
            let acceleration = wn * wn * (target - displacement) - 2 * wn * velocity
            velocity += acceleration * dt
            displacement += velocity * dt
            values[index] = displacement
            previous = times[index]
        }

        let target = t - readDelay
        if target <= times[0] { return min(max(values[0], 0), 1.1) }
        if target >= times[count - 1] { return min(max(values[count - 1], 0), 1.1) }
        var index = 0
        while index + 1 < count, times[index + 1] < target { index += 1 }
        let x0 = times[index]
        let x1 = times[index + 1]
        let fraction = min(max((target - x0) / max(x1 - x0, 1e-9), 0), 1)
        let y0 = values[index]
        let y1 = values[index + 1]
        let before = values[max(index - 1, 0)]
        let after = values[min(index + 2, count - 1)]
        let tangent0 = (y1 - before) * 0.5
        let tangent1 = (after - y0) * 0.5
        let f2 = fraction * fraction
        let f3 = f2 * fraction
        let value = (2 * f3 - 3 * f2 + 1) * y0
            + (f3 - 2 * f2 + fraction) * tangent0
            + (-2 * f3 + 3 * f2) * y1
            + (f3 - f2) * tangent1
        return min(max(value, 0), 1.1)
    }
}
#endif
