import PaseoStore
import SwiftUI

@testable import PaseoUI

/// The terminal stage as the app builds it: every terminal stays mounted, the selected one is
/// visible and hit-testable, the others keep their streams (`TerminalStageEntry`). It hosts the
/// real `PaseoTerminalView`, so the representable's lifecycle (zero-frame `makeUIView`, then
/// layout, `updateUIView`'s visibility wiring) is the production one.
struct HarnessTerminalStageScreen: View {
    let store: TerminalsStore
    let selection: HarnessStageSelection
    let terminalIds: [String]

    var body: some View {
        ZStack {
            ForEach(terminalIds, id: \.self) { terminalId in
                let isSelected = selection.selected == terminalId
                PaseoTerminalView(store: store, terminalId: terminalId, isVisible: isSelected)
                    .opacity(isSelected ? 1 : 0)
                    .allowsHitTesting(isSelected)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
