#if canImport(UIKit)
import Synchronization
import SwiftUI

/// Where a composer control actually landed, for the simulator harness. Inert in production:
/// `active` stays false, so no geometry observer is installed and nothing is evaluated.
///
/// Each control records two frames: its painted shape (`visual`: the 36 pt disc or capsule) and
/// its touch frame (`hit`: the 44 pt target). The harness compares their centres with the row and
/// with the field's first laid-out line, so "the buttons line up" is a number, not an eye.
///
/// The mutable state is a `Mutex`: the probe is written from UIKit layout (`layoutSubviews`) and
/// read from SwiftUI geometry observers and tests, so it needs its own isolation rather than an
/// unchecked shared global.
enum ComposerControlProbe {
    /// The mutex is the synchronization; the stored values are trivial (`Bool`, a frame). Marked
    /// unchecked only because `CGRect`'s Sendable conformance is not guaranteed across every SDK.
    private struct ProbeState: @unchecked Sendable {
        var active = false
        var frames: [String: CGRect] = [:]
        /// The composer field's first laid-out line, in window coordinates.
        var textLine: CGRect?
    }

    private static let state = Mutex(ProbeState())

    static var active: Bool {
        get { state.withLock { $0.active } }
        set { state.withLock { $0.active = newValue } }
    }

    static var frames: [String: CGRect] {
        state.withLock { $0.frames }
    }

    /// Written by `ComposerUITextView.layoutSubviews` while the probe is active.
    static var textLine: CGRect? {
        state.withLock { $0.textLine }
    }

    static func report(_ id: String, _ frame: CGRect) {
        state.withLock { $0.frames[id] = frame }
    }

    static func reportTextLine(_ frame: CGRect) {
        state.withLock { $0.textLine = frame }
    }

    /// Clears the recorded frames. `active` is left as it is: tests set it around a measurement
    /// and reset the frames between cases.
    static func reset() {
        state.withLock {
            $0.frames = [:]
            $0.textLine = nil
        }
    }
}

extension View {
    /// Records this view's frame under `id` while the harness is active. Layout-neutral: the
    /// observer is a clear background, so adding it cannot move the control it measures.
    func composerControlProbe(_ id: String) -> some View {
        background {
            if ComposerControlProbe.active {
                Color.clear
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { frame in
                        ComposerControlProbe.report(id, frame)
                    }
            }
        }
    }
}
#endif
