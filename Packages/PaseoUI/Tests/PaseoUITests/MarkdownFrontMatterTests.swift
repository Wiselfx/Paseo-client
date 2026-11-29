import Testing

@testable import PaseoUI

struct MarkdownFrontMatterTests {
    @Test func separatesYAMLFrontMatterFromTheMarkdownBody() {
        let source = """
            ---
            name: release-beta
            description: Cut a beta release
            allowed-tools:
              - Bash
              - Read
            ---
            # Release beta

            Ship it.
            """
        let document = MarkdownFrontMatterDocument.parse(source)
        #expect(document.rows.map(\.key) == ["name", "description", "allowed-tools"])
        #expect(
            document.rows.map(\.value) == [
                "release-beta", "Cut a beta release", "Bash, Read",
            ])
        #expect(document.body == "# Release beta\n\nShip it.")
    }

    @Test func formatsNestedMetadataWithoutFlatteningIt() {
        let source = """
            ---
            metadata:
              audience: maintainers
              stable: true
            ---
            Body
            """
        let document = MarkdownFrontMatterDocument.parse(source)
        #expect(document.rows.count == 1)
        #expect(document.rows.first?.key == "metadata")
        #expect(document.rows.first?.value == "audience: maintainers\nstable: true")
        #expect(document.body == "Body")
    }

    @Test func leavesTheDocumentIntactWhenFrontMatterIsInvalid() {
        let source = "---\nname: [broken\n---\nBody\n"
        let document = MarkdownFrontMatterDocument.parse(source)
        #expect(document.rows.isEmpty)
        #expect(document.body == source)
    }

    @Test func leavesTheDocumentIntactWhenYAMLRejectsExcessiveAliases() {
        let aliases = Array(repeating: "*item", count: 101).joined(separator: ", ")
        let source = "---\nitem: &item value\nitems: [\(aliases)]\n---\nBody\n"
        let document = MarkdownFrontMatterDocument.parse(source)
        #expect(document.rows.isEmpty)
        #expect(document.body == source)
    }

    @Test func doesNotTreatAThematicBreakAsFrontMatter() {
        let source = "Introduction\n\n---\n\nBody\n"
        let document = MarkdownFrontMatterDocument.parse(source)
        #expect(document.rows.isEmpty)
        #expect(document.body == source)
    }

    @Test func readsScalarsQuotesFlowListsAndComments() {
        let source = """
            ---
            version: 1.0
            enabled: false
            tags: [alpha, "be ta"]
            title: 'It''s #1'
            count: 0x10
            empty:
            ---
            Body
            """
        let document = MarkdownFrontMatterDocument.parse(source)
        #expect(
            document.rows.map(\.value) == [
                "1", "false", "alpha, be ta", "It's #1", "16", "null",
            ])
    }

    @Test func readsBlockScalars() {
        let folded = """
            ---
            description: >
              A folded line
              across two.
            ---
            Body
            """
        #expect(MarkdownFrontMatterDocument.parse(folded).rows.first?.value == "A folded line across two.\n")

        let literal = """
            ---
            command: |
              first
              second
            ---
            Body
            """
        #expect(MarkdownFrontMatterDocument.parse(literal).rows.first?.value == "first\nsecond\n")
    }

    @Test func handlesBOMAndCRLFLineEndings() {
        let source = "\u{FEFF}---\r\nname: windows\r\n---\r\nBody"
        let document = MarkdownFrontMatterDocument.parse(source)
        #expect(document.rows.map(\.key) == ["name"])
        #expect(document.rows.map(\.value) == ["windows"])
        #expect(document.body == "Body")
    }
}
