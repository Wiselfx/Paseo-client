import Foundation
import Testing

@testable import PaseoUI

@Suite("Changelog parser")
struct ChangelogParserTests {
    private func release(_ markdown: String) -> ChangelogRelease? {
        ChangelogParser.parse(markdown).first
    }

    @Test func readsTheShapeTheChangelogIsAuthoredInToday() {
        let releases = ChangelogParser.parse(
            """
            # Changelog

            ## 0.8.0-beta.1 - 2026-09-08

            - **Plugin providers:** Plugins can add providers.
            - **Faster diffs:** Diffs load sooner.

            ### Plugins

            - Added provider contributions ([#4314](https://example.com/4314))

            ### Fixed

            - Fixed the mobile terminal keyboard closing

            ## 0.7.2 - 2026-09-02

            ### Fixed

            - Fixed a thing
            """)

        #expect(
            releases == [
                ChangelogRelease(
                    version: "0.8.0-beta.1",
                    date: "2026-09-08",
                    highlights:
                        "- **Plugin providers:** Plugins can add providers.\n- **Faster diffs:** Diffs load sooner.",
                    sections: [
                        ChangelogSection(
                            title: "Plugins",
                            body:
                                "- Added provider contributions ([#4314](https://example.com/4314))"),
                        ChangelogSection(
                            title: "Fixed", body: "- Fixed the mobile terminal keyboard closing"),
                    ]),
                ChangelogRelease(
                    version: "0.7.2",
                    date: "2026-09-02",
                    highlights: "",
                    sections: [ChangelogSection(title: "Fixed", body: "- Fixed a thing")]),
            ])
    }

    @Test func dropsEverythingAboveTheFirstReleaseHeading() {
        let parsed = release("# Changelog\n\nAll notable changes.\n\n## 1.0.0 - 2026-01-01\n\n- One\n")
        #expect(parsed?.highlights == "- One")
        #expect(parsed?.sections.isEmpty == true)
    }

    @Test func returnsNothingForADocumentWithNoReleases() {
        #expect(ChangelogParser.parse("").isEmpty)
        #expect(ChangelogParser.parse("# Changelog\n\nNothing yet.\n").isEmpty)
    }

    struct HeadingCase: Sendable {
        let heading: String
        let version: String
        let date: String
    }

    @Test(
        "Release headings",
        arguments: [
            HeadingCase(heading: "## 1.2.3 - 2026-01-01", version: "1.2.3", date: "2026-01-01"),
            HeadingCase(heading: "## 1.2.3", version: "1.2.3", date: ""),
            HeadingCase(
                heading: "## [1.2.3] - 2026-01-01", version: "1.2.3", date: "2026-01-01"),
            HeadingCase(heading: "## v1.2.3 - 2026-01-01", version: "1.2.3", date: "2026-01-01"),
            HeadingCase(heading: "## 1.2.3 — 2026-01-01", version: "1.2.3", date: "2026-01-01"),
            HeadingCase(heading: "## 1.2.3 – 2026-01-01", version: "1.2.3", date: "2026-01-01"),
            HeadingCase(
                heading: "## 1.2.3 (2026-01-01)", version: "1.2.3", date: "2026-01-01"),
            HeadingCase(
                heading: "## 1.2.3 - January 1, 2026", version: "1.2.3",
                date: "January 1, 2026"),
            HeadingCase(
                heading: "## [1.2.3](https://example.com/v1.2.3) - 2026-01-01",
                version: "1.2.3", date: "2026-01-01"),
            HeadingCase(heading: "## Unreleased", version: "Unreleased", date: ""),
            HeadingCase(heading: "## [Unreleased]", version: "Unreleased", date: ""),
            HeadingCase(
                heading: "##   1.2.3   -   2026-01-01   ", version: "1.2.3",
                date: "2026-01-01"),
            HeadingCase(
                heading: "## 1.2.3 - 2026-01-01 ##", version: "1.2.3", date: "2026-01-01"),
            HeadingCase(
                heading: "   ## 1.2.3 - 2026-01-01", version: "1.2.3", date: "2026-01-01"),
            HeadingCase(
                heading: "## 0.8.0-beta.1 - 2026-09-08", version: "0.8.0-beta.1",
                date: "2026-09-08"),
        ]
    )
    func parsesAReleaseHeading(_ testCase: HeadingCase) {
        let parsed = release("\(testCase.heading)\n\n- Entry\n")
        #expect(parsed?.version == testCase.version)
        #expect(parsed?.date == testCase.date)
    }

    @Test func keepsBothEntriesWhenAVersionAppearsTwice() {
        let releases = ChangelogParser.parse(
            "## 1.0.0 - 2026-01-02\n\n- Two\n\n## 1.0.0 - 2026-01-01\n\n- One\n")
        #expect(releases.map(\.date) == ["2026-01-02", "2026-01-01"])
    }

    @Test func doesNotTreatADeeperHeadingAsARelease() {
        let releases = ChangelogParser.parse("## 1.0.0 - 2026-01-01\n\n#### Deep\n\n- One\n")
        #expect(releases.count == 1)
        #expect(releases.first?.highlights == "#### Deep\n\n- One")
    }

    @Test func doesNotTreatAnUnspacedHashRunAsAHeading() {
        let releases = ChangelogParser.parse("## 1.0.0 - 2026-01-01\n\n##notaheading\n")
        #expect(releases.count == 1)
        #expect(releases.first?.highlights == "##notaheading")
    }

    @Test func namesSectionsFromTheDocumentInsteadOfAFixedList() {
        let parsed = release(
            "## 1.0.0 - 2026-01-01\n\n### Security\n\n- One\n\n### Deprecated\n\n- Two\n")
        #expect(parsed?.sections.map(\.title) == ["Security", "Deprecated"])
    }

    @Test func keepsASectionThatHasAHeadingButNoBody() {
        let parsed = release(
            "## 1.0.0 - 2026-01-01\n\n### Fixed\n\n### Added\n\n- One\n")
        #expect(
            parsed?.sections == [
                ChangelogSection(title: "Fixed", body: ""),
                ChangelogSection(title: "Added", body: "- One"),
            ])
    }

    @Test func keepsABareSectionHeadingAsAnUntitledSection() {
        let parsed = release("## 1.0.0 - 2026-01-01\n\n###\n\n- One\n")
        #expect(parsed?.sections == [ChangelogSection(title: "", body: "- One")])
    }

    @Test func hasNoHighlightsWhenTheReleaseOpensWithASection() {
        let parsed = release("## 1.0.0 - 2026-01-01\n\n### Fixed\n\n- One\n")
        #expect(parsed?.highlights == "")
        #expect(parsed?.sections == [ChangelogSection(title: "Fixed", body: "- One")])
    }

    @Test func readsTheSummaryParagraphsOlderEntriesOpenedWithAsHighlights() {
        let parsed = release(
            "## 1.0.0 - 2026-01-01\n\nDaemon restarts keep terminals.\n\nMore here.\n\n### Added\n\n- One\n")
        #expect(parsed?.highlights == "Daemon restarts keep terminals.\n\nMore here.")
        #expect(parsed?.sections == [ChangelogSection(title: "Added", body: "- One")])
    }

    @Test func keepsAReleaseThatIsOnlyProse() {
        let parsed = release("## 1.0.0 - 2026-01-01\n\nJust a note.\n")
        #expect(parsed?.highlights == "Just a note.")
        #expect(parsed?.sections.isEmpty == true)
    }

    @Test func passesBlockKindsItDoesNotInterpretThroughUntouched() {
        let body = """
            > [!WARNING]
            > This release drops macOS 12.

            | Platform | Status |
            | --- | --- |
            | macOS | Shipped |

            ![Screenshot](https://example.com/shot.png)

            <video src="https://example.com/demo.mp4" controls></video>
            """
        let parsed = release("## 1.0.0 - 2026-01-01\n\n### Notes\n\n\(body)\n")
        #expect(parsed?.sections.first?.body == body)
    }

    @Test func doesNotSplitOnAHeadingInsideAFencedCodeBlock() {
        let source = """
            ## 1.0.0 - 2026-01-01

            ### Added

            ```md
            ## 9.9.9 - 2099-01-01
            ### Fake section
            ```

            - Real entry
            """
        let releases = ChangelogParser.parse(source)
        #expect(releases.count == 1)
        #expect(
            releases.first?.sections == [
                ChangelogSection(
                    title: "Added",
                    body: "```md\n## 9.9.9 - 2099-01-01\n### Fake section\n```\n\n- Real entry")
            ])
    }

    @Test func tracksTildeFencesAndLongerFenceRuns() {
        let source = """
            ## 1.0.0 - 2026-01-01

            ~~~~
            ## 9.9.9
            ```
            ~~~~

            - Real entry
            """
        #expect(ChangelogParser.parse(source).count == 1)
    }

    @Test func doesNotSplitOnAHeadingInsideAFenceNestedInAListItem() {
        let source = """
            ## 1.0.0 - 2026-01-01

            - Entry with a sample

              ```
              ## 9.9.9
              ```
            """
        #expect(ChangelogParser.parse(source).count == 1)
    }

    @Test func readsCRLFDocuments() {
        let releases = ChangelogParser.parse(
            "## 1.0.0 - 2026-01-01\r\n\r\n### Fixed\r\n\r\n- One\r\n")
        #expect(
            releases == [
                ChangelogRelease(
                    version: "1.0.0", date: "2026-01-01", highlights: "",
                    sections: [ChangelogSection(title: "Fixed", body: "- One")])
            ])
    }

    @Test func formatsISODatesAndLeavesAnythingElseAsAuthored() {
        #expect(ChangelogParser.formatDate("September 8, 2026") == "September 8, 2026")
        #expect(ChangelogParser.formatDate("") == "")
        let formatted = ChangelogParser.formatDate("2026-09-08")
        #expect(formatted.contains("2026"))
        #expect(formatted != "2026-09-08")
    }
}
