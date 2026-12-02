import XCTest
import SwiftSoup

final class DuplicateIdSelectorPathTest: XCTestCase {
    private func assertRoundTrip(_ element: Element, in root: Element,
                                 file: StaticString = #filePath, line: UInt = #line) throws {
        let path = try element.cssSelector()
        XCTAssertEqual(try root.select(path).map(ObjectIdentifier.init), [ObjectIdentifier(element)],
                       path, file: file, line: line)
    }

    func testRepeatedIdsOnTargetsAndAncestors() throws {
        let doc = try SwiftSoup.parse("<main id='unique'><section id='row:1'><b id=price>10</b></section><section id='row:1'><b id=price>20</b></section></main>")
        for element in try doc.select("section, b") {
            try assertRoundTrip(element, in: doc)
        }
        XCTAssertEqual(try doc.select("main").first()?.cssSelector(), "#unique")
        let second = try XCTUnwrap(doc.select("section").last())
        try second.removeAttr("id")
        XCTAssertEqual(try doc.select("section").first()?.cssSelector(), #"#row\:1"#)
    }

    func testRootTagCanAlsoAppearFurtherDownTheTree() throws {
        let doc = try SwiftSoup.parseXML("<row><item id='x'/><row><item id='x'/></row></row>")
        for item in try doc.select("#x") { try assertRoundTrip(item, in: doc) }
        let root = try XCTUnwrap(doc.children().first())
        try root.remove()
        for item in try root.select("#x") { try assertRoundTrip(item, in: root) }

        let fragment = try SwiftSoup.parseXML("<row id='x'/><!-- gap --><row id='x'/>")
        for row in fragment.children() { try assertRoundTrip(row, in: fragment) }
    }

    func testDetachedTreeUsesItsOwnIdScope() throws {
        let doc = try SwiftSoup.parse("<article><i id=x></i><i id=x></i></article><i id=x></i>")
        let article = try XCTUnwrap(doc.select("article").first())
        try article.remove()
        for child in article.children() { try assertRoundTrip(child, in: article) }
        try article.child(0).remove()
        XCTAssertEqual(try article.child(0).cssSelector(), "#x")
    }

    func testLateTopLevelXmlSiblingUsesBoundedUniquePathAcrossComments() throws {
        var source = ""
        let siblingCount = 40
        for index in 0..<siblingCount {
            source += "<row id='same'/><!-- between \(index) -->"
        }
        let doc = try SwiftSoup.parseXML(source)
        let targets = doc.children()
        let target = try XCTUnwrap(targets.last())
        let path = try target.cssSelector()
        XCTAssertEqual(path, ":root ~ *:eq(\(siblingCount - 1))")
        XCTAssertEqual(try doc.select(path).map(ObjectIdentifier.init), [ObjectIdentifier(target)])
    }
}
