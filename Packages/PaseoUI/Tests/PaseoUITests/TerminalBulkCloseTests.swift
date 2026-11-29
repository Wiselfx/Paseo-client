import PaseoStore
import Testing

@testable import PaseoUI

/// SA35: which chips the terminal rail's bulk close actions target, and the confirmation copy.
/// The rail is horizontal, so `before`/`after` read as "to the left"/"to the right".
struct TerminalBulkCloseTests {
    private let terminals = [
        TerminalInfo(id: "t1", name: "one"),
        TerminalInfo(id: "t2", name: "two"),
        TerminalInfo(id: "t3", name: "three"),
    ]

    @Test func beforeTargetsTheChipsBeforeTheMenuChip() {
        #expect(
            TerminalBulkClose.targets(.before, in: terminals, selectedId: "t2").map(\.id) == ["t1"])
        #expect(TerminalBulkClose.targets(.before, in: terminals, selectedId: "t1").isEmpty)
    }

    @Test func afterTargetsTheChipsAfterTheMenuChip() {
        #expect(
            TerminalBulkClose.targets(.after, in: terminals, selectedId: "t2").map(\.id) == ["t3"])
        #expect(TerminalBulkClose.targets(.after, in: terminals, selectedId: "t3").isEmpty)
    }

    @Test func othersTargetsEveryOtherChip() {
        #expect(
            TerminalBulkClose.targets(.others, in: terminals, selectedId: "t2").map(\.id)
                == ["t1", "t3"])
        #expect(TerminalBulkClose.targets(.others, in: [terminals[0]], selectedId: "t1").isEmpty)
    }

    @Test func missingChipTargetsNothing() {
        #expect(TerminalBulkClose.targets(.others, in: terminals, selectedId: "missing").isEmpty)
    }

    @Test func confirmationNamesThePlacementAndCount() {
        let close = TerminalBulkClose(placement: .others, terminals: terminals)
        #expect(close.count == 3)
        #expect(close.title == "Close other tabs?")
        #expect(
            close.message
                == "This will close 3 terminals. Any running process in a closed terminal will be stopped immediately."
        )
    }
}
