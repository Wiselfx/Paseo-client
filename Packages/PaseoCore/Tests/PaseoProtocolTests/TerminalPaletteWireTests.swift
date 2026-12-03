import Foundation
import Testing

@testable import PaseoProtocol

/// The terminal palette fields added by d9497fb1e4: `defaultColors` on create and the live
/// `palette` input message. The create field is additive; the input is gated in the store.
@Suite(.timeLimit(.minutes(2))) struct TerminalPaletteWireTests {
    private let colors = TerminalDefaultColors(
        foreground: "#101010", background: "#FCFCFB", cursor: "#202020")

    private func object(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func createTerminalEncodesDefaultColors() throws {
        let request = CreateTerminalRequest(
            cwd: "/w", workspaceId: "ws", name: "shell", defaultColors: colors)
        let json = try object(request)
        let encoded = try #require(json["defaultColors"] as? [String: Any])
        #expect(encoded["foreground"] as? String == "#101010")
        #expect(encoded["background"] as? String == "#FCFCFB")
        #expect(encoded["cursor"] as? String == "#202020")
    }

    @Test func cursorIsOptionalAndNilIsOmitted() throws {
        let request = CreateTerminalRequest(
            cwd: "/w",
            defaultColors: TerminalDefaultColors(foreground: "#000", background: "#FFF"))
        let json = try object(request)
        let encoded = try #require(json["defaultColors"] as? [String: Any])
        #expect(encoded["cursor"] == nil)
        #expect(encoded["foreground"] as? String == "#000")

        let plain = try object(CreateTerminalRequest(cwd: "/w"))
        #expect(plain["defaultColors"] == nil)
    }

    @Test func invalidHexIsRejected() throws {
        let bad = TerminalDefaultColors(foreground: "red", background: "#000")
        #expect(throws: TerminalPaletteError.self) {
            try JSONEncoder().encode(
                CreateTerminalRequest(cwd: "/w", defaultColors: bad))
        }
        #expect(throws: TerminalPaletteError.self) {
            try JSONEncoder().encode(
                TerminalDefaultColors(foreground: "#12", background: "#000"))
        }
    }

    @Test func hexValidatorMatchesTheWireSchema() {
        for valid in ["#abc", "#AABBCC", "#aabbccdd"] {
            #expect(TerminalDefaultColors.isValidHex(valid), "\(valid) should be valid")
        }
        for invalid in ["abc", "#ab", "#12345", "#GGGGGG", "", "#AABBCCD"] {
            #expect(!TerminalDefaultColors.isValidHex(invalid), "\(invalid) should be invalid")
        }
    }

    @Test func paletteInputEncodesIntentAndColors() throws {
        let input = TerminalInput.palette(colors, intent: .claim, terminalId: "term")
        let json = try object(input)
        #expect(json["terminalId"] as? String == "term")
        let message = try #require(json["message"] as? [String: Any])
        #expect(message["type"] as? String == "palette")
        #expect(message["intent"] as? String == "claim")
        let encoded = try #require(message["defaultColors"] as? [String: Any])
        #expect(encoded["foreground"] as? String == "#101010")
        #expect(encoded["background"] as? String == "#FCFCFB")
    }

    @Test func paletteKeyIsTheDedupeIdentity() {
        #expect(colors.key == "#101010|#FCFCFB|#202020")
        #expect(
            TerminalDefaultColors(foreground: "#000", background: "#FFF").key == "#000|#FFF|")
    }
}
