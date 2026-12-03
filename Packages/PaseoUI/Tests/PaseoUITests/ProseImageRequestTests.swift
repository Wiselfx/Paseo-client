#if canImport(UIKit)
import PaseoProtocol
import PaseoStore
import XCTest

@testable import PaseoUI

/// f4a6d7841c: a rejected image destination is rejected before the daemon read, so a host is
/// never asked to read a UNC share or a device namespace. The fake records every request type.
@MainActor
final class ProseImageRequestTests: XCTestCase {
    func testRejectedImagePathsSendNoFileRequest() async throws {
        let page = try SyntheticHistory.page(turns: 1)
        let client = SyntheticDaemonClient(page: page)
        let session = HostSession(client: client)
        let store = session.conversation(for: SyntheticHistory.agentId)
        var waited = 0
        while store.phase != .ready && waited < 500 {
            try await Task.sleep(for: .milliseconds(20))
            waited += 1
        }
        XCTAssertEqual(store.phase, .ready, "the synthetic page never became ready")

        let controller = ChatController(session: session, store: store)
        let rejected = [
            "/\\host\\share\\x.png",
            "\\/host/share/x.png",
            "file:///\\\\host\\share\\x.png",
            "file:///%5C%5Chost%5Cshare%5Cx.png",
        ]
        for source in rejected {
            XCTAssertEqual(ProseImageSource.classify(source), .rejected, source)
            controller.presentInlineImage(MarkdownImage(source: source, alt: ""))
        }
        try await Task.sleep(for: .milliseconds(100))

        XCTAssertFalse(
            client.requestedTypes.contains(FileExplorerRequest.type),
            "a rejected image path reached the daemon: \(client.requestedTypes)")
    }
}
#endif
