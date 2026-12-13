import XCTest
@testable import SwiftSoup

final class DocumentTypeRoundTripTest: XCTestCase {
    private func assertRoundTrip(_ markup: String, publicID: String, systemID: String,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        for xml in [false, true] {
            for tracked in [false, true] {
                let parser = (xml ? Parser.xmlParser() : Parser.htmlParser())
                    .settings(ParseSettings(xml, xml, tracked))
                let doc = try parser.parseInput(markup + "<root></root>", "")
                let node = try XCTUnwrap(doc.childNode(0) as? DocumentType)
                XCTAssertEqual(try node.attr("publicId"), publicID, file: file, line: line)
                XCTAssertEqual(try node.attr("systemId"), systemID, file: file, line: line)
                let clone = try XCTUnwrap(doc.copy() as? Document)
                for document in [doc, clone] {
                    document.outputSettings().prettyPrint(pretty: false)
                    for output in [try document.outerHtml(),
                                   String(decoding: try document.outerHtmlUTF8WithoutSourceReuse(), as: UTF8.self)] {
                        let reparsed = try parser.parseInput(output, "")
                        let reparsedType = try XCTUnwrap(reparsed.childNode(0) as? DocumentType)
                        for (key, expected) in [("publicId", publicID), ("systemId", systemID),
                                                ("pubSysKey", try node.attr("pubSysKey"))] {
                            XCTAssertEqual(try reparsedType.attr(key), expected, output, file: file, line: line)
                        }
                    }
                }
            }
        }
    }

    func testIdentifiersContainingDoubleQuotesRoundTrip() throws {
        try assertRoundTrip(#"<!DOCTYPE root PUBLIC 'a"b' 'c"d'>"#, publicID: #"a"b"#, systemID: #"c"d"#)
        try assertRoundTrip(#"<!DOCTYPE root SYSTEM 'a"b'>"#, publicID: "", systemID: #"a"b"#)
    }

    func testIdentifiersContainingSingleQuotesKeepDoubleQuotedDelimiters() throws {
        try assertRoundTrip(#"<!DOCTYPE root PUBLIC "a'b" "c'd">"#, publicID: "a'b", systemID: "c'd")
    }

    func testEmptyPublicIdentifierDoesNotBecomeTheSystemIdentifier() throws {
        try assertRoundTrip(#"<!DOCTYPE root PUBLIC "" "example.dtd">"#, publicID: "", systemID: "example.dtd")
    }

    func testExplicitWhitespaceIdentifiersArePreserved() throws {
        try assertRoundTrip(#"<!DOCTYPE root PUBLIC " " " ">"#, publicID: " ", systemID: " ")
        try assertRoundTrip(#"<!DOCTYPE root SYSTEM " ">"#, publicID: "", systemID: " ")
    }

    func testRequiredEmptyIdentifiersAreWritten() throws {
        for (keyword, expected) in [("PUBLIC", #"<!doctype root PUBLIC "">"#),
                                    ("SYSTEM", #"<!doctype root SYSTEM "">"#)] {
            let node = DocumentType(Array("root".utf8), Array(keyword.utf8), [], [], [])
            XCTAssertEqual(try node.outerHtml(), expected)
        }
    }

    func testXmlPublicDoctypeIncludesAnEmptySystemLiteral() throws {
        let doc = try SwiftSoup.parseXML(#"<!DOCTYPE root PUBLIC "public-id" ""><root />"#)
        doc.outputSettings().prettyPrint(pretty: false)
        XCTAssertEqual(String(decoding: try doc.outerHtmlUTF8WithoutSourceReuse(), as: UTF8.self),
                       #"<!DOCTYPE root PUBLIC "public-id" ""><root />"#)
    }

    func testMutatedIdentifiersChooseSafeDelimiters() throws {
        let doc = try SwiftSoup.parseXML(#"<!DOCTYPE root PUBLIC "old" "old.dtd"><root />"#)
        doc.outputSettings().prettyPrint(pretty: false)
        let node = try XCTUnwrap(doc.childNode(0) as? DocumentType)
        try node.attr("publicId", #"new "public""#)
        try node.attr("systemId", #"new "system""#)
        let output = try doc.outerHtml()
        let reparsed = try SwiftSoup.parseXML(output)
        let reparsedType = try XCTUnwrap(reparsed.childNode(0) as? DocumentType)
        XCTAssertEqual(try reparsedType.attr("publicId"), #"new "public""#)
        XCTAssertEqual(try reparsedType.attr("systemId"), #"new "system""#)
    }
}
