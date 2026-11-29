import Foundation
import PaseoProtocol
import Testing
@testable import PaseoUI

/// `AutoMergeAvailability` mirrors upstream's forge merge-capability derivation, so the menu
/// offers only the methods the repository allows and arms only when the forge says it can.
struct AutoMergeAvailabilityTests {
    private func status(_ extras: String) throws -> CheckoutPrStatus {
        let json = """
            {"url":"https://example.test/change/1","title":"Fixture","state":"OPEN",
             "baseRefName":"main","headRefName":"feature","isMerged":false\(extras)}
            """
        return try JSONDecoder().decode(CheckoutPrStatus.self, from: Data(json.utf8))
    }

    private let githubFacts = """
        "mergeStateStatus":"BLOCKED","autoMergeRequest":null,
         "viewerCanEnableAutoMerge":true,"viewerCanDisableAutoMerge":true,
         "repository":{"autoMergeAllowed":true,"mergeCommitAllowed":false,
          "squashMergeAllowed":true,"rebaseMergeAllowed":false},
         "isMergeQueueEnabled":false,"isInMergeQueue":false
        """

    private var githubSpecific: String { "\"forge\":\"github\",\"forgeSpecific\":{\"forge\":\"github\",\n" + githubFacts + "}" }
    private var githubPolicy: String { "\"github\":{" + githubFacts + "}" }

    @Test func githubOffersOnlyAllowedMethods() throws {
        let availability = AutoMergeAvailability(
            status: try status("," + githubSpecific))
        #expect(availability.hasFacts)
        #expect(availability.canEnable)
        #expect(!availability.isEnabled)
        #expect(availability.allowedMethods == [PullRequestMergeMethod.squash])
    }

    @Test func githubRequiresBlockedMergeState() throws {
        let facts = githubPolicy.replacing("BLOCKED", with: "CLEAN")
        let availability = AutoMergeAvailability(status: try status("," + facts))
        #expect(!availability.canEnable)
    }

    @Test func githubQueueBlocksEnabling() throws {
        let facts = githubPolicy.replacing("\"isInMergeQueue\":false", with: "\"isInMergeQueue\":true")
        let availability = AutoMergeAvailability(status: try status("," + facts))
        #expect(availability.isBlockedByQueue)
        #expect(!availability.canEnable)
    }

    @Test func githubArmedStateAndDisarmPermission() throws {
        let facts = githubPolicy
            .replacing("\"autoMergeRequest\":null", with: "\"autoMergeRequest\":{\"mergeMethod\":\"SQUASH\"}")
            .replacing("\"viewerCanDisableAutoMerge\":true", with: "\"viewerCanDisableAutoMerge\":false")
        let availability = AutoMergeAvailability(status: try status("," + facts))
        #expect(availability.isEnabled)
        #expect(!availability.canEnable)
        #expect(!availability.canDisable)
    }

    @Test func draftIsNeverEligible() throws {
        let availability = AutoMergeAvailability(
            status: try status(", \"isDraft\":true," + githubPolicy))
        #expect(!availability.canEnable)
    }

    @Test func legacyGithubFactsStillDerive() throws {
        // No `forgeSpecific`: an older daemon sends only the legacy `github` mirror.
        let availability = AutoMergeAvailability(status: try status("," + githubPolicy))
        #expect(availability.hasFacts)
        #expect(availability.allowedMethods == [PullRequestMergeMethod.squash])
    }

    @Test func gitlabArmedStateComesFromItsOwnFacts() throws {
        let facts = """
            "forge":"gitlab","forgeSpecific":{"forge":"gitlab",
             "mergeWhenPipelineSucceeds":true,"pipelineStatus":"success"}
            """
        let availability = AutoMergeAvailability(status: try status("," + facts))
        #expect(availability.hasFacts)
        #expect(availability.isEnabled)
        #expect(availability.canDisable)
        #expect(!availability.canEnable)
        #expect(availability.allowedMethods == AutoMergeAvailability.allMethods)
    }

    @Test func gitlabEnablesOnlyWhileAPipelineRuns() throws {
        let running = """
            "forge":"gitlab","forgeSpecific":{"forge":"gitlab",
             "mergeWhenPipelineSucceeds":false,"pipelineStatus":"running"}
            """
        let runningAvailability = AutoMergeAvailability(status: try status("," + running))
        #expect(runningAvailability.canEnable)

        let finished = running.replacing("\"running\"", with: "\"success\"")
        let finishedAvailability = AutoMergeAvailability(status: try status("," + finished))
        #expect(!finishedAvailability.canEnable)
    }
}
