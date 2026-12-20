import XCTest
import SwiftSoup

final class XmlFragmentMutationTest: XCTestCase {
    func testDetachedXMLContextsKeepXMLFragmentParsing() throws {
        let doc = try SwiftSoup.parseXML("<root xmlns:s='http://www.w3.org/2000/svg'/>")
        let root = try XCTUnwrap(doc.children().first())
        try root.remove()
        for context in [root, try XCTUnwrap(root.copy() as? Element)] {
            try context.html("<Mixed A='1' a='2'/><s:rect/>")
            XCTAssertEqual(context.children().map { $0.tagName() }, ["Mixed", "s:rect"])
            XCTAssertEqual(context.children().last()?.namespace(), .svg)
            XCTAssertEqual(context.children().first()?.getAttributes()?.get(key: "A"), "1")
            XCTAssertEqual(context.children().first()?.getAttributes()?.get(key: "a"), "2")
        }
    }

    func testEditsInheritNamespacesAndRestoreThemBetweenSiblings() throws {
        let xml = """
        <root xmlns="http://www.w3.org/1999/xhtml" xmlns:s="http://www.w3.org/2000/svg">
          <section xmlns:s="http://www.w3.org/1998/Math/MathML" xmlns:S="http://www.w3.org/2000/svg"><slot/></section>
        </root>
        """
        let original = try SwiftSoup.parseXML(xml)
        for doc in [original, original.copy() as! Document] {
            let section = try XCTUnwrap(doc.select("section").first())
            let slot = try XCTUnwrap(section.children().first())
            try slot.html("""
                <p/><s:mi/><g xmlns="" xmlns:s="http://www.w3.org/2000/svg"><s:path/></g>
                <s:mo/><rect xmlns="http://www.w3.org/2000/svg"/><span/><S:path/>
                """)
            XCTAssertEqual(slot.children().map { $0.namespace() }, [.html, .mathml, .other, .mathml, .svg, .html, .svg])
            XCTAssertEqual(slot.child(2).children().first()?.namespace(), .svg)
            try slot.before("<s:mn/>")
            try section.after("<s:circle/>")
            XCTAssertEqual(section.children().first()?.namespace(), .mathml)
            XCTAssertEqual(doc.children().first()?.children().last()?.namespace(), .svg)
        }
    }

    func testEditsUseCurrentDeclarationsAndLeaveStandaloneFragmentsUnbound() throws {
        let doc = try SwiftSoup.parseXML("<root xmlns='http://www.w3.org/2000/svg'><slot/></root>")
        let root = try XCTUnwrap(doc.children().first())
        let slot = try XCTUnwrap(root.children().first())
        try root.attr("xmlns", "http://www.w3.org/1998/Math/MathML")
        try slot.append("<mi/>")
        XCTAssertEqual(slot.children().first()?.namespace(), .mathml)
        try slot.attr("xmlns", "")
        try slot.prepend("<plain/>")
        XCTAssertEqual(slot.children().first()?.namespace(), .other)
        let plain = try Parser.parseXmlFragment("<plain/>", "").first as? Element
        XCTAssertEqual(plain?.namespace(), .other)
    }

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
