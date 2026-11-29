import Foundation
import Testing

@testable import PaseoStore

// RC11: port of upstream `app/src/components/markdown/fence/mermaid/source-policy.test.ts`.
// A refused source is shown as code; remote fetch is then unreachable for that diagram.
struct MermaidSourcePolicyTests {
    @Test("resource-bearing constructs are refused")
    func rejectsResourceBearingConstructs() {
        #expect(MermaidSourcePolicy.isUnsafe("flowchart TD\n  A@{ img: \"https://x/y.png\" }"))
        #expect(MermaidSourcePolicy.isUnsafe("flowchart TD\n  A@{ icon: 'pack:name' }"))
        #expect(
            MermaidSourcePolicy.isUnsafe(
                "%%{init: {\"themeCSS\": \"a { color: red }\"}}%%\ngraph TD"))
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[url(http://x)]"))
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[@import 'x']"))
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"<img src=x>\"]"))
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"<i class=x>styled</i>\"]"))
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"&#60;img src=x&#62;\"]"))
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"</b>\"]"))
    }

    /// Every `@{ ... }` shape-data construct is refused, including quoted and escaped
    /// yaml keys that mermaid would still parse into a resource-bearing property.
    @Test("all shape-data constructs are refused, including yaml key evasions")
    func rejectsShapeData() {
        #expect(MermaidSourcePolicy.isUnsafe("flowchart TD\n  A@{ \"img\": \"https://x/y.png\" }"))
        #expect(MermaidSourcePolicy.isUnsafe("flowchart TD\n  A@{ 'img': 'https://x/y.png' }"))
        #expect(
            MermaidSourcePolicy.isUnsafe(
                "flowchart TD\n  A@{ \"\\u0069mg\": \"https://x/y.png\" }"))
        #expect(
            MermaidSourcePolicy.isUnsafe(
                "flowchart TD\n  A@{ \"\\u{69}mg\": \"https://x/y.png\" }"))
        #expect(
            MermaidSourcePolicy.isUnsafe("flowchart TD\n  A@{ \"\\x69mg\": \"https://x/y.png\" }"))
        #expect(
            MermaidSourcePolicy.isUnsafe(
                "flowchart TD\n  A@{ \"\\U00000069mg\": \"https://attacker/x\" }"))
        #expect(MermaidSourcePolicy.isUnsafe("flowchart TD\n  A@{ \"icon\": \"pack:name\" }"))
        #expect(
            MermaidSourcePolicy.isUnsafe(
                "flowchart TD\n  A@{ ? img # comment\n  : \"https://attacker/x\" }"))
        #expect(
            MermaidSourcePolicy.isUnsafe(
                "flowchart TD\n  A@{ dummy: &k img\n  ? *k # comment\n  : \"https://attacker/x\" }"))
    }

    @Test("out-of-range escapes fail closed without trapping")
    func failsClosedForOutOfRangeEscapes() {
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"\\u{110000} disguised\"]"))
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"\\u{FFFFFF} disguised\"]"))
        // Upstream keeps a lone UTF-16 code unit here; Swift has no such scalar, so the
        // source is refused rather than decoded.
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"\\uD800 disguised\"]"))
    }

    @Test("ordinary diagrams, including formatting-only labels, are allowed")
    func allowsOrdinaryDiagrams() {
        #expect(!MermaidSourcePolicy.isUnsafe("flowchart TD\n  A[Start] --> B{Choice}"))
        #expect(!MermaidSourcePolicy.isUnsafe("graph TD\n A[\"line one<br>line two\"]"))
        #expect(!MermaidSourcePolicy.isUnsafe("graph TD\n A[\"line one<br/>line two\"]"))
        #expect(!MermaidSourcePolicy.isUnsafe("graph TD\n A[\"<i>formatted</i>\"]"))
        #expect(!MermaidSourcePolicy.isUnsafe("sequenceDiagram\n  Alice->>Bob: a < b and x > y"))
        #expect(MermaidSourcePolicy.isUnsafe("flowchart TD\n  A@{ shape: rect }"))
    }

    /// The raw text can hide a construct behind an escape; decoding before matching is what
    /// catches it. Passes are sequential, as upstream's chained replaces are.
    @Test("escaped constructs are decoded before matching")
    func decodesEscapesBeforeMatching() {
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"\\u003cimg src=x>\"]"))
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"\\x3cimg src=x>\"]"))
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"\\u0075rl(http://x)\"]"))
        // A brace escape can form the escape the next pass decodes.
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"\\u{5c}u0075rl(http://x)\"]"))
    }

    /// Quotes and backslashes are dropped from the decoded text, so a quote cannot split a
    /// key or URL into something the denylist misses.
    @Test("quoting characters are stripped before matching")
    func stripsQuoting() {
        #expect(MermaidSourcePolicy.isUnsafe("graph TD\n A[\"u\\\"rl(http://x)\"]"))
    }
}
