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

    @Test func rejectsDuplicateKeysAtEveryDepth() {
        let topLevel = "---\nname: one\nname: two\n---\nBody\n"
        let topDocument = MarkdownFrontMatterDocument.parse(topLevel)
        #expect(topDocument.rows.isEmpty)
        #expect(topDocument.body == topLevel)

        let nested = "---\nmetadata:\n  a: 1\n  a: 2\n---\nBody\n"
        let nestedDocument = MarkdownFrontMatterDocument.parse(nested)
        #expect(nestedDocument.rows.isEmpty)
        #expect(nestedDocument.body == nested)

        let flow = "---\ntags: {a: 1, a: 2}\n---\nBody\n"
        let flowDocument = MarkdownFrontMatterDocument.parse(flow)
        #expect(flowDocument.rows.isEmpty)
        #expect(flowDocument.body == flow)
    }

    @Test func readsAFlowMappingRoot() {
        let source = "---\n{a: 1, b: two}\n---\nBody"
        let document = MarkdownFrontMatterDocument.parse(source)
        #expect(document.rows.map(\.key) == ["a", "b"])
        #expect(document.rows.map(\.value) == ["1", "two"])
        #expect(document.body == "Body")

        let empty = MarkdownFrontMatterDocument.parse("---\n{}\n---\nBody")
        #expect(empty.rows.isEmpty)
        #expect(empty.body == "Body")
    }

    @Test func readsFlowCollectionsAsBlockNodes() {
        let source = """
            ---
            metadata: {audience: maintainers, stable: true}
            items:
              - {a: 1}
              - {b: 2}
            ---
            Body
            """
        let document = MarkdownFrontMatterDocument.parse(source)
        #expect(document.rows.map(\.key) == ["metadata", "items"])
        #expect(document.rows.map(\.value) == [
            "audience: maintainers\nstable: true", "- a: 1\n- b: 2",
        ])
        #expect(document.body == "Body")
    }

    @Test func leavesTheDocumentIntactWhenTheRootIsASequence() {
        let source = "---\n[a, b]\n---\nBody"
        let document = MarkdownFrontMatterDocument.parse(source)
        #expect(document.rows.isEmpty)
        #expect(document.body == source)
    }
}
