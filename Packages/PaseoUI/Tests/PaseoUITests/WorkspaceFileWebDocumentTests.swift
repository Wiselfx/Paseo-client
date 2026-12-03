#if canImport(UIKit)
import Foundation
import Testing

@testable import PaseoUI

/// The sandbox document injection: the head rules must land inside a real `<head>`, never inside a
/// `<header>` or other body element that merely starts with the same letters.
struct WorkspaceFileWebDocumentTests {
    @Test func headerOnlyFragmentIsWrappedNotMatchesHead() throws {
        let source = "<header>Title</header><p>Body</p>"
        let document = WorkspaceFileWebDocument.html(source, dark: false)
        // No `<head>` and no `<html>`: the whole fragment is wrapped in a proper document.
        #expect(document.hasPrefix("<!DOCTYPE html><html><head>"))
        #expect(document.contains("<body>\(source)</body>"))
        // The rules sit inside the head, before the body's header.
        let head = try #require(document.range(of: "<head>"))
        let marker = try #require(document.range(of: "Content-Security-Policy"))
        #expect(head.lowerBound < marker.lowerBound)
    }

    @Test func insertionGoesInsideAnExistingHead() throws {
        let source = "<!DOCTYPE html><HTML><HEAD ><title>x</title></HEAD><body>hi</body></HTML>"
        let document = WorkspaceFileWebDocument.html(source, dark: true)
        let policy = try #require(document.range(of: "Content-Security-Policy"))
        let headClose = try #require(
            document.range(of: "</HEAD>", options: .caseInsensitive))
        #expect(policy.lowerBound < headClose.lowerBound)
    }

    @Test func normalDocumentKeepsSourceAroundTheHead() {
        let source = "<html><head><title>t</title></head><body>content</body></html>"
        let document = WorkspaceFileWebDocument.html(source, dark: false, baseHref: "paseo-file://w/")
        #expect(document.hasPrefix("<html><head><base href=\"paseo-file://w/\">"))
        #expect(document.contains("</head><body>content</body></html>"))
    }
}
#endif
