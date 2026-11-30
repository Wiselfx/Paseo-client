import Foundation
import SwiftTerm
import UIKit

/// A `TerminalViewDelegate` that records the bytes the emulator would send to the PTY, so a test
/// can assert exactly what a keyboard sequence produces.
@MainActor
final class HarnessTerminalDelegate: TerminalViewDelegate {
    private(set) var sent: [UInt8] = []
    private(set) var sendCalls = 0
    private(set) var size: (cols: Int, rows: Int)?

    /// Everything sent so far, as text (control bytes appear as themselves).
    var text: String { String(decoding: sent, as: UTF8.self) }

    func clear() {
        sent.removeAll()
        sendCalls = 0
    }

    func send(source: TerminalView, data: ArraySlice<UInt8>) {
        sent.append(contentsOf: data)
        sendCalls += 1
    }

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) {
        size = (newCols, newRows)
    }

    func setTerminalTitle(source: TerminalView, title: String) {}
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}
    func scrolled(source: TerminalView, position: Double) {}
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) {}
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) {}
}
