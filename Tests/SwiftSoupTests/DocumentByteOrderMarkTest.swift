import Foundation
import XCTest
import SwiftSoup

final class DocumentByteOrderMarkTest: XCTestCase {
    func testSignatureDoesNotStartTheBodyBeforeTheDoctypeAndHead() throws {
        let html = "\u{FEFF}<!doctype html><html><head><title>Feed</title></head><body><p>Entry</p></body></html>"
        let bytes = Array(html.utf8)
        let docs = try [SwiftSoup.parse(html), SwiftSoup.parse(Data(bytes)),
                        SwiftSoup.parse(withBytes: { parse in try bytes.withUnsafeBufferPointer { try parse($0) } })]
        for doc in docs {
            XCTAssertTrue(doc.getChildNodes().first is DocumentType)
            XCTAssertEqual(try doc.select("head > title").text(), "Feed")
            XCTAssertEqual(try doc.body()?.text(), "Entry")
            doc.outputSettings().prettyPrint(pretty: false)
            let entry = try XCTUnwrap(doc.select("p").first())
            XCTAssertEqual(try entry.outerHtml(), "<p>Entry</p>")
            try entry.text("Edited")
            let reparsed = try SwiftSoup.parse(Data(doc.outerHtmlUTF8()))
            XCTAssertEqual(try reparsed.select("head > title").text(), "Feed")
            XCTAssertEqual(try reparsed.select("body > p").text(), "Edited")
        }
    }

    func testXmlDeclarationIsFirstAndOnlyOneInitialSignatureIsConsumed() throws {
        let xml = "\u{FEFF}<?xml version='1.0'?><Root>A\u{FEFF}B</Root>"
        for tracked in [true, false] {
            let parser = Parser.xmlParser().settings(ParseSettings(true, true, tracked))
            let doc = try parser.parseInput(xml, "")
            XCTAssertTrue(doc.getChildNodes().first is XmlDeclaration)
            XCTAssertEqual(try doc.select("Root").text(), "A\u{FEFF}B")
            let repeated = try parser.parseInput("\u{FEFF}\u{FEFF}<Root/>", "")
            XCTAssertEqual((repeated.getChildNodes().first as? TextNode)?.getWholeText(), "\u{FEFF}")
        }
    }

    func testFragmentContentKeepsAnInitialZeroWidthNoBreakSpace() throws {
        let doc = try SwiftSoup.parse("<p></p>")
        let p = try XCTUnwrap(doc.select("p").first())
        try p.append("\u{FEFF}entry")
        XCTAssertEqual(p.textNodes().first?.getWholeText(), "\u{FEFF}entry")
    }
}
