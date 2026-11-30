#if canImport(UIKit)
import SwiftUI

/// Where a composer control actually landed, for the simulator harness. Inert in production:
/// `active` stays false, so no geometry observer is installed and nothing is evaluated.
///
/// Each control records two frames: its painted shape (`visual`: the 36 pt disc or capsule) and
/// its touch frame (`hit`: the 44 pt target). The harness compares their centres with the row and
/// with the field's first laid-out line, so "the buttons line up" is a number, not an eye.
enum ComposerControlProbe {
    nonisolated(unsafe) static var active = false
    nonisolated(unsafe) static var frames: [String: CGRect] = [:]
    /// The composer field's first laid-out line, in window coordinates. Written by
    /// `ComposerUITextView.layoutSubviews` while the probe is active.
    nonisolated(unsafe) static var textLine: CGRect?

    static func report(_ id: String, _ frame: CGRect) {
        frames[id] = frame
    }

    static func reportTextLine(_ frame: CGRect) {
        textLine = frame
    }

    static func reset() {
        frames = [:]
        textLine = nil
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
