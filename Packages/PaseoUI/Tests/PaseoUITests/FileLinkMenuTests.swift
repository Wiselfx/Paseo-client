#if canImport(UIKit)
import Foundation
import Testing

@testable import PaseoUI

/// cb5bcb5a60: the ordered actions a long-press menu offers on a chat file link.
struct FileLinkMenuTests {
    private func model(
        path: String, line: FileLineTarget? = nil, display: String? = nil
    ) -> FileLinkMenuModel {
        FileLinkMenuModel(
            target: FilePathLinks.Target(path: path, line: line),
            displayPath: display ?? path)
    }

    @Test func fileOffersOpenRevealCopyShareInOrder() {
        let model = model(path: "src/app.ts")
        #expect(!model.isDirectory)
        #expect(model.actions == [.open, .reveal, .copyPath, .share])
        #expect(model.path == "src/app.ts")
    }

    @Test func directoryOffersRevealAndCopyOnly() {
        let model = model(path: "src/components/")
        #expect(model.isDirectory)
        #expect(model.actions == [.reveal, .copyPath])
    }

    @Test func aVersionLikeDirectoryNeedsItsTrailingSlash() {
        #expect(model(path: "docs/v1.2/").isDirectory)
        #expect(model(path: "docs/v1.2/").actions == [.reveal, .copyPath])
        // Without the slash the written link is a file (upstream settles this with a lookup).
        #expect(!model(path: "docs/v1.2").isDirectory)
    }

    @Test func extensionlessFilesKeepShare() {
        for name in ["Makefile", "LICENSE", "Dockerfile"] {
            let model = model(path: name)
            #expect(!model.isDirectory, "\(name) is a file")
            #expect(model.actions == [.open, .reveal, .copyPath, .share])
        }
    }

    @Test func lineSuffixIsDroppedFromTheCopiedPath() {
        let fromHash = model(
            path: "src/app.ts", line: FileLineTarget(start: 12), display: "src/app.ts#L12")
        #expect(fromHash.path == "src/app.ts")
        #expect(fromHash.actions == [.open, .reveal, .copyPath, .share])

        let fromColon = model(
            path: "src/app.ts", line: FileLineTarget(start: 12, end: 20), display: "src/app.ts:12-20")
        #expect(fromColon.path == "src/app.ts")
    }

    @Test func windowsLookingPathCopiesVerbatim() {
        let windows = model(path: "C:\\Temp\\debug.md", display: "C:\\Temp\\debug.md")
        #expect(windows.path == "C:\\Temp\\debug.md")
        #expect(windows.actions == [.open, .reveal, .copyPath, .share])
    }

    @Test func absoluteWorkspacePathUsesTheRelativeDisplayPath() {
        let model = model(path: "/home/agent/proj/src/app.ts", display: "src/app.ts")
        #expect(model.path == "src/app.ts")
        #expect(!model.isDirectory)
    }

    @Test func lineTargetMakesAnExtensionlessPathAFile() {
        let model = model(path: "Makefile", line: FileLineTarget(start: 3), display: "Makefile")
        #expect(!model.isDirectory)
        #expect(model.actions == [.open, .reveal, .copyPath, .share])
    }
}
#endif
