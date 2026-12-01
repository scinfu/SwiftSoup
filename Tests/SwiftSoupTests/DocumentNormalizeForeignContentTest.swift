import XCTest
@testable import SwiftSoup

final class DocumentNormalizeForeignContentTest: XCTestCase {
    func testNormalizationKeepsForeignHeadElementsInsideSvg() throws {
        let doc = Document("")
        let html = try doc.appendElement("html")
        let svg = try html.appendElement("svg")
        svg.elementNamespace = .svg
        let foreignHead = try svg.appendElement("head")
        foreignHead.elementNamespace = .svg
        try foreignHead.appendElement("title").text("SVG title")
        let htmlHead = try html.appendElement("head")
        try htmlHead.appendElement("title").text("Page title")
        try html.appendElement("body")

        try doc.normalise()

        XCTAssertTrue(svg.parent() === html)
        XCTAssertTrue(foreignHead.parent() === svg)
        XCTAssertTrue(htmlHead.parent() === html)
        XCTAssertEqual(try foreignHead.select("title").text(), "SVG title")
        XCTAssertEqual(try htmlHead.select("title").text(), "Page title")
    }

    func testNormalizationCreatesHtmlStructureWithoutConsumingForeignNamesakes() throws {
        let doc = Document("")
        let html = try doc.appendElement("html")
        let svg = try html.appendElement("svg")
        svg.elementNamespace = .svg
        let foreignHead = try svg.appendElement("head")
        foreignHead.elementNamespace = .svg
        let foreignBody = try svg.appendElement("body")
        foreignBody.elementNamespace = .svg

        try doc.normalise()

        XCTAssertTrue(foreignHead.parent() === svg)
        XCTAssertTrue(foreignBody.parent() === svg)
        XCTAssertNotNil(doc.head())
        XCTAssertNotNil(doc.body())
        XCTAssertFalse(doc.head() === foreignHead)
        XCTAssertFalse(doc.body() === foreignBody)
    }

    func testNormalizationRetainsNameBasedMergingForXmlDocuments() throws {
        let doc = try SwiftSoup.parseXML("<html><head><a /></head><head><b /></head><body><c /></body><body><d /></body></html>")
        try doc.normalise()

        XCTAssertEqual(try doc.select("head").size(), 1)
        XCTAssertEqual(try doc.select("body").size(), 1)
        XCTAssertEqual(try doc.head()?.children().array().map { $0.tagName() }, ["a", "b"])
        XCTAssertEqual(try doc.body()?.children().array().map { $0.tagName() }, ["c", "d"])
    }
}
