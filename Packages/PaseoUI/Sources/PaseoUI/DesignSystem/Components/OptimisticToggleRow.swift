#if canImport(UIKit)
import SwiftUI

/// A config-backed switch that answers the finger at once: the row shows the new value in the
/// same frame and settles only on the host's answer. The host's value (`isOn`) never changes
/// optimistically, so a rejected save reverts on its own and the page's error banner explains why
/// (DESIGN.md §2, §9).
///
/// It composes `ListRow`, so the row keeps the one row layout; it is not a second row style. Extra
/// taps while a save is in flight are ignored rather than queued: there is one value, not a history.
///
/// - Parameter isOn: The host's value, read from the config. This view never writes it.
/// - Parameter isAvailable: False until the config loads; the switch has nowhere to save.
/// - Parameter save: Writes the new value; returns false when the host rejected it.
struct OptimisticToggleRow: View {
    let title: String
    var subtitle: String? = nil
    var systemImage: String? = nil
    let isOn: Bool
    var isAvailable: Bool = true
    var accessibilityIdentifier: String? = nil
    let save: @MainActor (Bool) async -> Bool

    /// The value the finger just chose, until the host answers. Nil means "show the host's value".
    @State private var pending: Bool?
    @State private var tick = 0
    @State private var failureTick = 0

    private var displayed: Bool { pending ?? isOn }

    var body: some View {
        Group {
            if let accessibilityIdentifier {
                row.accessibilityIdentifier(accessibilityIdentifier)
            } else {
                row
            }
        }
        // Only an unloaded config disables the control; a save in flight must not dim the page.
        .disabled(!isAvailable)
        .paseoFeedback(.selection, trigger: tick)
        .paseoFeedback(.failure, trigger: failureTick)
    }

    private var row: some View {
        ListRow(
            title: title,
            subtitle: subtitle,
            systemImage: systemImage,
            accessory: .toggle(
                Binding(
                    get: { displayed },
                    set: { set($0) })))
    }

    private func set(_ value: Bool) {
        guard isAvailable, pending == nil else { return }
        pending = value
        tick += 1
        Task {
            let saved = await save(value)
            pending = nil
            if !saved { failureTick += 1 }
        }
    }
}
#endif
