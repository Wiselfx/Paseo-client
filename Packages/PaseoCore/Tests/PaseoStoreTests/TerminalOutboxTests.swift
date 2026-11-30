import Foundation
import Testing

@testable import PaseoStore

@Suite struct TerminalOutboxTests {
    private func inputs(_ outbox: inout TerminalOutbox) -> [String] {
        var result: [String] = []
        while let entry = outbox.take() {
            switch entry {
            case .input(let terminalId, let text): result.append("\(terminalId):\(text)")
            case .message: result.append("message")
            }
        }
        return result
    }

    @Test func neighbouringInputForOneTerminalMerges() {
        var outbox = TerminalOutbox()
        outbox.append(.input(terminalId: "a", text: "he"))
        outbox.append(.input(terminalId: "a", text: "llo"))
        #expect(outbox.count == 1)
        #expect(inputs(&outbox) == ["a:hello"])
    }

    @Test func aMessageIsABarrier() {
        var outbox = TerminalOutbox()
        outbox.append(.input(terminalId: "a", text: "1"))
        outbox.append(.message {})
        outbox.append(.input(terminalId: "a", text: "2"))
        outbox.append(.input(terminalId: "a", text: "3"))
        #expect(inputs(&outbox) == ["a:1", "message", "a:23"])
    }

    @Test func differentTerminalsNeverMerge() {
        var outbox = TerminalOutbox()
        outbox.append(.input(terminalId: "a", text: "1"))
        outbox.append(.input(terminalId: "b", text: "2"))
        outbox.append(.input(terminalId: "a", text: "3"))
        #expect(inputs(&outbox) == ["a:1", "b:2", "a:3"])
    }

    @Test func takeOnEmptyIsNil() {
        var outbox = TerminalOutbox()
        #expect(outbox.take() == nil)
        #expect(outbox.isEmpty)
    }
}
