#if canImport(UIKit)
import Foundation
import Testing

@testable import PaseoUI

/// f4a6d7841c: plugin READMEs and the changelog are author-controlled Markdown. Only absolute
/// https links and images may act; everything else stays inert (no toast, no opener).
struct PluginOverviewMarkdownTests {
    @Test("https links open")
    func httpsLinksOpen() {
        #expect(PluginOverviewMarkdown.httpsURL("https://example.com/guide") != nil)
        #expect(PluginOverviewMarkdown.httpsURL("https://example.com/a?b=c#d") != nil)
        #expect(PluginOverviewMarkdown.httpsURL("  https://example.com/a  ") != nil)
    }

    @Test("other schemes and relative links are ignored")
    func otherSchemesAreInert() {
        let blocked = [
            "http://example.com/guide",
            "mailto:hello@example.com",
            "tel:+15555550100",
            "javascript:alert(1)",
            "paseo://open",
            "myapp://thing",
            "file:///etc/passwd",
            "/relative/path",
            "example.com/guide",
            "",
            "   ",
            "https://",
        ]
        for raw in blocked {
            #expect(PluginOverviewMarkdown.httpsURL(raw) == nil, "\(raw) must not open")
        }
    }

    @Test("https images render; local image sources are not used")
    func imageSources() {
        #expect(PluginOverviewMarkdown.httpsURL("https://example.com/shot.png") != nil)
        #expect(PluginOverviewMarkdown.httpsURL("./shot.png") == nil)
        #expect(PluginOverviewMarkdown.httpsURL("/abs/shot.png") == nil)
        #expect(PluginOverviewMarkdown.httpsURL("file:///abs/shot.png") == nil)
        #expect(PluginOverviewMarkdown.httpsURL("\\\\host\\share\\shot.png") == nil)
    }

    @MainActor
    @Test("the action policy opens only https links and copies code")
    func actionPolicy() throws {
        let https = try #require(URL(string: "https://example.com/guide"))
        let http = try #require(URL(string: "http://example.com/guide"))
        let script = try #require(URL(string: "javascript:alert(1)"))
        var opened: [URL] = []
        var copied: [String] = []

        @MainActor
        func send(_ action: MarkdownAction) {
            PluginOverviewMarkdown.handle(
                action, open: { opened.append($0) }, copy: { copied.append($0) })
        }
        send(.openLink(https))
        send(.openLink(http))
        send(.openLink(script))
        send(.copyCode("let value = 1"))
        send(.image(MarkdownImage(source: "https://example.com/shot.png", alt: "shot")))

        #expect(opened == [https])
        #expect(copied == ["let value = 1"])
    }
}
#endif
