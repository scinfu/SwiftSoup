import XCTest
import SwiftSoup

final class XmlOutputEscapingTest: XCTestCase {
    func testRebuildingXmlKeepsAttributesAndTextWellFormed() throws {
        let doc = try SwiftSoup.parseXML("<item threshold='&lt;'>A&#xa0;B</item>")
        let item = try XCTUnwrap(doc.children().first())
        let rebuilt = try item.outerHtml()
        XCTAssertTrue(rebuilt.contains("threshold=\"&lt;\""))
        XCTAssertTrue(rebuilt.contains("A&#xa0;B"))
        doc.outputSettings().prettyPrint(pretty: false)
        try item.attr("threshold", "a<b & c")
        try item.text("A\u{a0}B ©")
        doc.outputSettings().charset(.ascii)
        XCTAssertEqual(try doc.outerHtml(), "<item threshold=\"a&lt;b &amp; c\">A&#xa0;B &#xa9;</item>")
    }

    func testDefaultFollowsSyntaxAndExplicitModeSurvivesCopies() throws {
        let settings = OutputSettings()
        settings.syntax(syntax: .xml)
        XCTAssertEqual(settings.escapeMode(), .xhtml)
        let clone = try XCTUnwrap(settings.copy() as? OutputSettings)
        clone.syntax(syntax: .html)
        XCTAssertEqual(clone.escapeMode(), .base)
        settings.escapeMode(.extended).syntax(syntax: .html).syntax(syntax: .xml)
        XCTAssertEqual(settings.escapeMode(), .extended)
        XCTAssertEqual((settings.copy() as? OutputSettings)?.escapeMode(), .extended)

        let doc = try SwiftSoup.parseXML("<item/>")
        doc.outputSettings().escapeMode(.extended)
        let item = try XCTUnwrap(doc.children().first())
        try item.attr("label", "<")
        XCTAssertTrue(try item.outerHtml().contains("label=\"&lt;\""))
    }

    func testCompactXmlRetainsSourceSpellingAndEscapesEditedNodes() throws {
        let source = "<feed><name x='&#60;'>entry</name><value>old</value></feed>"
        let doc = try SwiftSoup.parseXML(source)
        doc.outputSettings().prettyPrint(pretty: false)
        XCTAssertEqual(try doc.outerHtml(), source)
        let value = try XCTUnwrap(doc.select("value").first())
        try value.attr("label", "<")
        XCTAssertEqual(try doc.outerHtml(), source.replacingOccurrences(of: "<value>", with: "<value label=\"&lt;\">"))
    }
}
