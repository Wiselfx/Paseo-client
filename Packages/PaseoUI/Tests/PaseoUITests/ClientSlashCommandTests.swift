#if canImport(UIKit)
import Testing

@testable import PaseoUI

/// The composer's client slash commands (CP20): upstream's declarations, aliases and the exact
/// one-token rule. Ported from `packages/app/src/client-slash-commands/index.test.ts`.
@Suite struct ClientSlashCommandTests {
    @Test func declaresTheCanonicalCommandsWithTheirAliases() {
        #expect(ClientSlashCommand.all.map(\.name) == ["exit", "clear"])
        #expect(ClientSlashCommand.all.map(\.aliases) == [["quit", "q"], ["new"]])
    }

    @Test func resolvesCanonicalNamesAndAliasesAfterTrimming() {
        #expect(ClientSlashCommand.resolve(in: " /quit ", hasAttachments: false) == .archiveAgent)
        #expect(ClientSlashCommand.resolve(in: "/exit", hasAttachments: false) == .archiveAgent)
        #expect(ClientSlashCommand.resolve(in: "/q", hasAttachments: false) == .archiveAgent)
        #expect(
            ClientSlashCommand.resolve(in: "/clear", hasAttachments: false)
                == .replaceAgentWithDraft)
        #expect(
            ClientSlashCommand.resolve(in: "/new", hasAttachments: false)
                == .replaceAgentWithDraft)
    }

    @Test func leavesArgumentsOrdinaryMessagesAndAttachmentsAlone() {
        #expect(ClientSlashCommand.resolve(in: "/clear now", hasAttachments: false) == nil)
        #expect(ClientSlashCommand.resolve(in: "/quit now", hasAttachments: false) == nil)
        #expect(ClientSlashCommand.resolve(in: "/provider-command", hasAttachments: false) == nil)
        #expect(ClientSlashCommand.resolve(in: "hello /quit", hasAttachments: false) == nil)
        #expect(ClientSlashCommand.resolve(in: "/quit", hasAttachments: true) == nil)
    }

    @Test func theMenuListsOneRowPerCommandAndMatchesAliases() {
        #expect(ClientSlashCommand.matching(nil).map(\.name) == ["exit", "clear"])
        #expect(ClientSlashCommand.matching("").map(\.name) == ["exit", "clear"])
        #expect(ClientSlashCommand.matching("qu").map(\.name) == ["exit"])
        // Substring, as upstream's scoreTextFields: `/it` still finds `/exit`.
        #expect(ClientSlashCommand.matching("it").map(\.name) == ["exit"])
        #expect(ClientSlashCommand.matching("e").map(\.name) == ["exit", "clear"])
        #expect(ClientSlashCommand.matching("ne").map(\.name) == ["clear"])
        #expect(ClientSlashCommand.matching("zz").isEmpty)
    }
}
#endif
