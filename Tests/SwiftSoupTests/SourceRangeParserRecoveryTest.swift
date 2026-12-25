import XCTest
@testable import SwiftSoup

final class SourceRangeParserRecoveryTest: XCTestCase {
    private func normalizedTree(_ html: String) throws -> String {
        let doc = try SwiftSoup.parse(html)
        doc.outputSettings().prettyPrint(pretty: false)
        return String(decoding: try doc.outerHtmlUTF8WithoutSourceReuse(), as: UTF8.self)
    }

    private func assertSourceTrackedRoundTrip(
        _ html: String,
        edit: ((Document) throws -> Void)? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let tracked = try SwiftSoup.parse(html)
        tracked.outputSettings().prettyPrint(pretty: false)
        try edit?(tracked)

        let untracked = try Parser.htmlParser()
            .settings(ParseSettings(false, false, false))
            .parseInput(html, "")
        untracked.outputSettings().prettyPrint(pretty: false)
        try edit?(untracked)

        let expected = try normalizedTree(try untracked.outerHtml())
        let outer = try tracked.outerHtml()
        let outerUTF8 = String(decoding: try tracked.outerHtmlUTF8(), as: UTF8.self)
        let outsideBody = String(decoding: try tracked.outerHtmlUTF8ReusingSourceOutsideBody(), as: UTF8.self)

        XCTAssertEqual(try normalizedTree(outer), expected, "outerHtml mismatch: \(outer)", file: file, line: line)
        XCTAssertEqual(try normalizedTree(outerUTF8), expected, "outerHtmlUTF8 mismatch: \(outerUTF8)", file: file, line: line)
        XCTAssertEqual(try normalizedTree(outsideBody), expected, "reusingSourceOutsideBody mismatch: \(outsideBody)", file: file, line: line)
    }

    func testFosteredNodeEditsDoNotSpliceBackIntoTableSource() throws {
        let html = "<html><head></head><body><table><tbody><b>x</b><tr><td>1</td></tr></tbody></table></body></html>"
        try assertSourceTrackedRoundTrip(html) { doc in
            _ = try XCTUnwrap(doc.select("b").first()).tagName("caption")
        }
        try assertSourceTrackedRoundTrip(html) { doc in
            _ = try XCTUnwrap(doc.select("b").first()).appendElement("tr")
        }
        try assertSourceTrackedRoundTrip(html) { doc in
            _ = try XCTUnwrap(doc.select("b").first()).tagName("script")
        }
    }

    func testLateHeadEntriesInvalidateCompletedHeadSourceRange() throws {
        for html in [
            "<html><head></head><title>X</title><body><p>hi</p></body></html>",
            "<html><head></head><meta charset=utf-8><body><p>hi</p></body></html>"
        ] {
            let doc = try SwiftSoup.parse(html)
            doc.outputSettings().prettyPrint(pretty: false)
            let head = try XCTUnwrap(doc.head())
            XCTAssertFalse(try head.outerHtml() == "<head></head>", html)

            try assertSourceTrackedRoundTrip(html)
            try assertSourceTrackedRoundTrip(html) { d in
                _ = try XCTUnwrap(d.select("p").first()).text("bye")
            }
            try assertSourceTrackedRoundTrip(html) { d in
                _ = try XCTUnwrap(d.select("html").first()).attr("lang", "en")
            }
        }
    }

    func testIgnoredDuplicateAttributesStayRemovedWhenPatchingSource() throws {
        try assertSourceTrackedRoundTrip("<html lang=en><head></head><body></body></html><html lang=fr>") {
            try $0.select("html").removeAttr("lang")
        }
        try assertSourceTrackedRoundTrip("<html><head></head><body lang=en></body></html><body lang=fr>") {
            try $0.select("body").removeAttr("lang")
        }
    }

    func testLateBodyAndHtmlMutationsInvalidateCompletedSourceRanges() throws {
        let cases = [
            "<html><head></head><body><p>hi</p></body><p>extra</p></html>",
            "<html><head></head><body><p>hi</p></body><!--c--></html>",
            "<html><head></head><body><p>hi</p></body>extra</html>",
            "<html><head></head><body><span></span></body><p>extra</p></html>",
            "<body><span></body><textarea>",
            "<html><head></head><body><p>hi</p></body><body class='x'></html>",
            "<html><head></head><body><p>hi</p></body></html><html lang='en'>"
        ]
        for html in cases {
            try assertSourceTrackedRoundTrip(html)
            try assertSourceTrackedRoundTrip(html) { d in
                _ = try XCTUnwrap(d.select("html").first()).attr("lang", "fr")
            }
            try assertSourceTrackedRoundTrip(html) { d in
                _ = try XCTUnwrap(d.body()).append("<em>z</em>")
            }
        }

        // Duplicate <html> nested inside an element that later has a child removed.
        try assertSourceTrackedRoundTrip("<option id='a0'><html id='a1'><hr><script></script></option>") { d in
            try d.select("script").remove()
        }
    }

    func testWhitespaceBetweenBodyAndHtmlEndTagsPreservesPatchedSerialization() throws {
        let html = "<!doctype html>\n<html>\n<head><title>Page</title></head>\n<body>\n<p>Hello</p>\n</body>\n</html>"
        let doc = try SwiftSoup.parse(html)
        doc.outputSettings().prettyPrint(pretty: false)
        _ = try XCTUnwrap(doc.select("p").first()).text("World")

        let patched = try doc.patchedOuterHtmlUTF8()
        XCTAssertNotNil(patched)
        XCTAssertEqual(
            String(decoding: try XCTUnwrap(patched), as: UTF8.self),
            "<!doctype html>\n<html>\n<head><title>Page</title></head>\n<body>\n<p>World</p>\n</body>\n</html>"
        )
    }

    func testImplicitlyPoppedActiveFormattingElementsDoNotReplayUnclosedSource() throws {
        for html in [
            "<b><i><u></i></b>x",
            "<em><a><u id='a0'>x</i>x</a></em> ",
            "<div><b><div><s id='a2'></div></b>x</div>"
        ] {
            try assertSourceTrackedRoundTrip(html)
            try assertSourceTrackedRoundTrip(html) { d in
                _ = try XCTUnwrap(d.body()).append("<span>z</span>")
            }
        }
    }

    func testUnclosedRcdataBreakoutDoesNotConsumeNextLessThanIntoSourceRange() throws {
        for html in [
            "<textarea>x<ul>",
            "<title>x<div>",
            "<div><textarea id='a'>hello<p>world</p></div>"
        ] {
            try assertSourceTrackedRoundTrip(html)
            try assertSourceTrackedRoundTrip(html) { d in
                _ = try XCTUnwrap(d.body()).addClass("k")
            }
        }
    }

    func testForeignContentUpdatesCurrentTokenAndDoesNotShrinkSourceRange() throws {
        try assertSourceTrackedRoundTrip("<!doctype html><i id='a0'></br><template><svg></script><script>x<pre>1")
        try assertSourceTrackedRoundTrip("<html><head></head><body><svg><g><rect/></g></svg><p>ok</p></body></html>") { d in
            _ = try XCTUnwrap(d.select("p").first()).text("edited")
        }
    }

    func testInBodyFramesetAndImageInvalidateEnclosingSourceRanges() throws {
        for (html, forbidden) in [
            ("<div><image src=foo></div>", "<image"),
            ("<div><p>One</p><frameset><frame src=foo></frameset></div>", "<frameset"),
            ("<html><head></head><div><frameset><frame src=foo></frameset></html>", "<div")
        ] {
            try assertSourceTrackedRoundTrip(html)
            try assertSourceTrackedRoundTrip(html) { d in
                _ = try XCTUnwrap(d.select("html").first()).attr("lang", "en")
            }

            let tracked = try SwiftSoup.parse(html)
            tracked.outputSettings().prettyPrint(pretty: false)
            XCTAssertFalse(try tracked.outerHtml().contains(forbidden), html)
            XCTAssertFalse(String(decoding: try tracked.outerHtmlUTF8(), as: UTF8.self).contains(forbidden), html)
        }
    }
}
