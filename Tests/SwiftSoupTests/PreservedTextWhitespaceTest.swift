import XCTest
@testable import SwiftSoup

final class PreservedTextWhitespaceTest: XCTestCase {
    func testEditingExistingTextPreservesInitialLineFeedInPatchedHTML() throws {
        for tag in ["pre", "listing", "textarea"] {
            let doc = try SwiftSoup.parse("<html><head></head><body><\(tag)>x</\(tag)></body></html>")
            doc.outputSettings().prettyPrint(pretty: false)
            let text = try XCTUnwrap(doc.select(tag).first()?.childNode(0) as? TextNode)
            text.text("\nx")
            let output = String(decoding: try doc.outerHtmlUTF8(), as: UTF8.self)
            let reparsed = try XCTUnwrap(SwiftSoup.parse(output).select(tag).first())
            XCTAssertEqual(try reparsed.text(trimAndNormaliseWhitespace: false), "\nx", output)
        }
    }

    func testLeadingLineFeedsSurviveRebuiltHTML() throws {
        for tag in ["pre", "listing", "textarea"] {
            for pretty in [false, true] {
                let doc = try SwiftSoup.parse("<\(tag)></\(tag)>")
                doc.outputSettings().prettyPrint(pretty: pretty)
                let target = try XCTUnwrap(doc.select(tag).first())
                for value in ["\n", "\rline", "\r\nline", "\n\none  two\n\tthree", "one  two\n\tthree"] {
                    try target.text(value)
                    let output = try target.outerHtml()
                    let reparsed = try XCTUnwrap(SwiftSoup.parse(output).select(tag).first())
                    XCTAssertEqual(try reparsed.text(trimAndNormaliseWhitespace: false), value, output)
                }
            }
        }
    }

    func testLeadingLineFeedWithReusedAndRebuiltSource() throws {
        for tag in ["pre", "listing", "textarea"] {
            let input = "<\(tag)>\n\nline</\(tag)>"
            let doc = try SwiftSoup.parse(input)
            doc.outputSettings().prettyPrint(pretty: false)
            let target = try XCTUnwrap(doc.select(tag).first())
            XCTAssertEqual(try target.outerHtml(), input)
            try target.attr("class", "edited")
            for html in [try target.outerHtml(), String(decoding: try doc.outerHtmlUTF8WithoutSourceReuse(), as: UTF8.self)] {
                let reparsed = try XCTUnwrap(SwiftSoup.parse(html).select(tag).first())
                XCTAssertEqual(try reparsed.text(trimAndNormaliseWhitespace: false), "\nline", html)
            }
        }
    }

    func testOnlyAnInitialHTMLTextTokenNeedsAnExtraLineFeed() throws {
        let doc = try SwiftSoup.parse("<pre></pre>")
        doc.outputSettings().prettyPrint(pretty: false)
        let pre = try XCTUnwrap(doc.select("pre").first())
        try pre.appendText("").appendText("\nline")
        XCTAssertEqual(try pre.outerHtml(), "<pre>\n\nline</pre>")
        try pre.prepend("<!--first-->")
        XCTAssertEqual(try pre.outerHtml(), "<pre><!--first-->\nline</pre>")
        try pre.text("\nline")
        doc.outputSettings().syntax(syntax: .xml)
        XCTAssertEqual(try pre.outerHtml(), "<pre>\nline</pre>")
    }

    func testPreWhitespaceSurvivesDeepInlineMarkupAndSerialization() throws {
        let text = "a  b\nc\td"
        for depth in [2, 8, 64] {
            let html = "<pre>" + String(repeating: "<span>", count: depth) + text + String(repeating: "</span>", count: depth) + "</pre>"
            for trackSource in [false, true] {
                let doc = try Parser.htmlParser().settings(ParseSettings(false, false, trackSource)).parseInput(html, "")
                let pre = try XCTUnwrap(doc.select("pre").first())
                let innermost = try XCTUnwrap(pre.select("span").last())
                XCTAssertEqual(try pre.text(), text)
                XCTAssertEqual(try doc.text(), text)
                XCTAssertEqual(innermost.ownText(), text)
                XCTAssertEqual(try pre.textUTF8(), Array(text.utf8))
                XCTAssertEqual(Array(try pre.textUTF8Slice()), Array(text.utf8))
                doc.outputSettings().prettyPrint(pretty: true)
                let output = StringBuilder()
                try pre.outerHtmlFastWithoutSourceReuse(output, 0, doc.outputSettings())
                XCTAssertEqual(output.toString(), html)
            }
        }
    }

    func testWhitespaceContextTracksRetaggingAndReparenting() throws {
        let doc = try SwiftSoup.parse("<pre><code><span>a  b\nc</span></code></pre><div id='destination'></div>")
        let pre = try XCTUnwrap(doc.select("pre").first())
        let code = try XCTUnwrap(doc.select("code").first())
        let destination = try XCTUnwrap(doc.getElementById("destination"))
        XCTAssertEqual(try code.text(), "a  b\nc")
        try pre.tagName("div")
        XCTAssertEqual(try code.text(), "a b c")
        try pre.tagName("pre")
        XCTAssertEqual(try code.text(), "a  b\nc")
        try destination.appendChild(code)
        XCTAssertEqual(try code.text(), "a b c")
        try pre.appendChild(code)
        XCTAssertEqual(try code.text(), "a  b\nc")
    }

    func testNormalizedTextGettersTrimPreservedTrailingWhitespaceConsistently() throws {
        for suffix in [" ", "\t", "\n", "\r", "\u{0C}", "\u{0B}", "\t\n "] {
            let doc = try SwiftSoup.parse("<pre id='target'></pre>")
            let target = try XCTUnwrap(doc.getElementById("target"))
            try target.text("value" + suffix)
            for scope in [target, doc] {
                XCTAssertEqual(try scope.text(), "value", suffix.debugDescription)
                XCTAssertEqual(try scope.textUTF8(), Array("value".utf8), suffix.debugDescription)
                XCTAssertEqual(Array(try scope.textUTF8Slice()), Array("value".utf8), suffix.debugDescription)
                XCTAssertEqual(try scope.text(trimAndNormaliseWhitespace: false), "value" + suffix)
            }
            XCTAssertEqual(try target.select(":contains(value\n)").size(), 0)
        }
    }
}
