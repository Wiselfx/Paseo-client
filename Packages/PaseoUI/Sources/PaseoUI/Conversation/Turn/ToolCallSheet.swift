#if canImport(UIKit)
import Foundation
import PaseoStore
import SwiftUI

/// What a compact-width tool step opens instead of growing inline: one call's details, or a file
/// run's, in a sheet, so the transcript keeps its one-line rows (upstream
/// `components/tool-call-sheet.tsx`, reached from `message.tsx` when
/// `shouldRenderInline = !isMobile`). The item carries the details as they stood when the sheet
/// opened; a running call's later output stays in the row until it is opened again, as upstream's
/// `ToolCallSheetData` snapshot does.
struct ToolCallSheet: View {
    let selection: ToolCallSheetSelection

    var body: some View {
        SheetScaffold(selection.title, detents: .mediumLarge) {
            ScrollView {
                VStack(alignment: .leading, spacing: Space.md) {
                    ForEach(selection.calls, id: \.callId) { call in
                        ClaudeToolCallDetail(call: call)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(Space.md)
            }
        }
    }
}

/// The value a compact tool step hands to `.sheet(item:)`: the sheet's title and the calls it
/// shows. A fresh identity per tap lets the same step open the sheet again after it closes.
struct ToolCallSheetSelection: Identifiable, Sendable {
    let id = UUID()
    let title: String
    let calls: [ToolCall]
}
#endif
