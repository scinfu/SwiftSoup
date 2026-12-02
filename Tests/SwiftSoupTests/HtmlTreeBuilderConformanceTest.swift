import XCTest
import SwiftSoup

final class HtmlTreeBuilderConformanceTest: XCTestCase {
    func testDialogMainAndSearchStartTagsCloseAnOpenParagraph() throws {
        for tag in ["dialog", "main", "search"] {
            let document = try SwiftSoup.parse("<p id='paragraph'>before<\(tag) id='block'>inside</\(tag)>after")
            let paragraph = try XCTUnwrap(document.getElementById("paragraph"), tag)
            let block = try XCTUnwrap(document.getElementById("block"), tag)

            XCTAssertEqual(try paragraph.text(), "before", tag)
            XCTAssertTrue(block.parent() === document.body(), tag)
        }
    }

    func testDialogMainAndSearchEndTagsCloseThroughNestedDivs() throws {
        for tag in ["dialog", "main", "search"] {
            let document = try SwiftSoup.parse(
                "<\(tag) id='container'><div id='nested'><span>inside</\(tag)><p id='after'>after</p>"
            )
            let container = try XCTUnwrap(document.getElementById("container"), tag)
            let after = try XCTUnwrap(document.getElementById("after"), tag)

            XCTAssertTrue(container.parent() === document.body(), tag)
            XCTAssertTrue(after.parent() === document.body(), tag)
        }
    }

    func testMainAndSearchAreSpecialBoundariesForGenericEndTags() throws {
        for tag in ["main", "search"] {
            let document = try SwiftSoup.parse(
                "<custom-box><\(tag) id='boundary'><span><em>inside</custom-box><p id='after'>after</p>"
            )
            let boundary = try XCTUnwrap(document.getElementById("boundary"), tag)
            let custom = try XCTUnwrap(document.select("custom-box").first(), tag)
            let emphasis = try XCTUnwrap(document.select("em").first(), tag)
            let after = try XCTUnwrap(document.getElementById("after"), tag)

            XCTAssertTrue(boundary.parent() === custom, tag)
            XCTAssertTrue(after.parent() === emphasis, tag)
        }
    }

    func testPreListingAndTextareaIgnoreOneInitialLiteralLineBreak() throws {
        for tag in ["pre", "listing", "textarea"] {
            for trackSource in [false, true] {
                for newline in ["\n", "\r", "\r\n"] {
                    let parser = Parser.htmlParser().settings(ParseSettings(false, false, trackSource))
                    let document = try parser.parseInput("<\(tag) id='target'>\(newline)first</\(tag)>", "")
                    let target = try XCTUnwrap(document.getElementById("target"), tag)
                    XCTAssertEqual(try target.text(trimAndNormaliseWhitespace: false), "first", "\(tag), \(newline.debugDescription), source tracking: \(trackSource)")
                }
            }

            let referenceDocument = try SwiftSoup.parse("<\(tag) id='reference'>&#10;first</\(tag)>")
            let reference = try XCTUnwrap(referenceDocument.getElementById("reference"), tag)
            XCTAssertEqual(try reference.text(trimAndNormaliseWhitespace: false), "first", "character reference: \(tag)")
        }

        let carriageReturnReference = try SwiftSoup.parse("<pre id='target'>&#13;first</pre>")
        let target = try XCTUnwrap(carriageReturnReference.getElementById("target"))
        XCTAssertEqual(try target.text(trimAndNormaliseWhitespace: false), "\rfirst")
    }

    func testACommentBeforeTheFirstCharacterTokenPreventsSkippingLaterLineBreak() throws {
        let document = try SwiftSoup.parse("<pre id='target'><!-- comment -->\nfirst</pre>")
        let target = try XCTUnwrap(document.getElementById("target"))

        XCTAssertEqual(try target.text(trimAndNormaliseWhitespace: false), "\nfirst")
    }
}
