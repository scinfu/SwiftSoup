import XCTest
import SwiftSoup

final class XmlFragmentMutationTest: XCTestCase {
    func testEditsInAnXmlDocumentUseXmlNestingAndNames() throws {
        let doc = try SwiftSoup.parseXML("<Feed><Entries/></Feed>")
        let entries = try XCTUnwrap(doc.select("Entries").first())
        try entries.html("<Entry DataKey='1'><link>permalink</link></Entry><Next/>")
        try entries.prepend("<First/>")
        let entry = try XCTUnwrap(entries.select("Entry").first())
        try entry.after("<After/>")
        try entry.before("<Before/>")
        try entry.wrap("<Wrapper><Slot/></Wrapper>")
        XCTAssertEqual(entries.children().map { $0.tagName() }, ["First", "Before", "Wrapper", "After", "Next"])
        XCTAssertEqual(try entries.select("Wrapper > Slot > Entry > link").text(), "permalink")
        XCTAssertTrue(try entry.outerHtml().contains("DataKey="))
    }

    func testParserSettingsFollowTheDocumentThroughACloneAndParserReuse() throws {
        let settings = ParseSettings(true, true, false, false)
        let parser = Parser.xmlParser().settings(settings)
        let original = try parser.parseInput("<Feed/>", "")
        _ = try parser.settings(.htmlDefault).parseInput("<other/>", "")
        for doc in [original, original.copy() as! Document] {
            let root = try XCTUnwrap(doc.children().first())
            doc.outputSettings().syntax(syntax: .html)
            try root.append("<Mixed data-x='discard'><link>text</link></Mixed>")
            let mixed = try XCTUnwrap(root.children().first())
            XCTAssertEqual(mixed.tagName(), "Mixed")
            XCTAssertFalse(mixed.hasAttr("data-x"))
            XCTAssertEqual(try mixed.select("link").text(), "text")
        }
    }

    func testHtmlDocumentKeepsHtmlContextEvenWithXmlOutput() throws {
        let doc = try Parser.htmlParser().settings(.preserveCase).parseInput("<table></table>", "")
        doc.outputSettings().syntax(syntax: .xml)
        let table = try XCTUnwrap(doc.select("table").first())
        try table.append("<tr><td><Mixed DataKey='keep'></Mixed></td></tr>")
        let mixed = try XCTUnwrap(table.select("tbody > tr > td > Mixed").first())
        XCTAssertEqual(mixed.tagName(), "Mixed")
        XCTAssertTrue(try mixed.outerHtml().contains("DataKey="))
    }
}
