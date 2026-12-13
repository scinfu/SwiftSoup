import XCTest
@testable import SwiftSoup

final class DocumentStructureNamespaceTest: XCTestCase {
    func testHeadAndBodyAccessorsPreferHTMLStructureOverForeignNamesakes() throws {
        let doc = Document("")
        let svg = try doc.appendElement("svg")
        svg.elementNamespace = .svg
        let foreignHead = try svg.appendElement("head")
        foreignHead.elementNamespace = .svg
        let foreignBody = try svg.appendElement("body")
        foreignBody.elementNamespace = .svg

        let html = try doc.appendElement("html")
        let htmlHead = try html.appendElement("head")
        let htmlBody = try html.appendElement("body")

        XCTAssertTrue(doc.head() === htmlHead)
        XCTAssertTrue(doc.body() === htmlBody)
        XCTAssertFalse(doc.head() === foreignHead)
        XCTAssertFalse(doc.body() === foreignBody)
    }

    func testForeignNamesakeDoesNotPruneNestedHtmlStructure() throws {
        let doc = Document("")
        let svg = try doc.appendElement("svg")
        svg.elementNamespace = .svg
        let foreignBody = try svg.appendElement("body")
        foreignBody.elementNamespace = .svg
        let foreignObject = try foreignBody.appendElement("foreignObject")
        foreignObject.elementNamespace = .svg
        let htmlBody = try foreignObject.appendElement("body")

        XCTAssertTrue(doc.body() === htmlBody)
    }

    func testXmlDocumentAccessorsRetainNameBasedLookup() throws {
        let doc = try SwiftSoup.parseXML("<root><head><title>x</title></head><body>ok</body></root>")
        XCTAssertEqual(try doc.head()?.text(), "x")
        XCTAssertEqual(try doc.body()?.text(), "ok")
    }
}
