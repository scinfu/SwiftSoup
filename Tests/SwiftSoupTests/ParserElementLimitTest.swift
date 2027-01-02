import XCTest
// Not @testable: verifies the public Parser API.
import SwiftSoup

final class ParserElementLimitTest: XCTestCase {
    private func assertIllegalArgument<T>(
        _ expression: @autoclosure () throws -> T,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        do {
            _ = try expression()
            XCTFail("Expected IllegalArgumentException", file: file, line: line)
        } catch Exception.Error(type: .IllegalArgumentException, _) {
            // expected
        } catch {
            XCTFail("Unexpected error: \(error)", file: file, line: line)
        }
    }

    func testDefaultMaxElementsIsUnlimited() {
        XCTAssertNil(Parser.htmlParser().getMaxElements())
        XCTAssertNil(Parser.xmlParser().getMaxElements())
    }

    func testFormattingReconstructionAmplificationIsBounded() throws {
        let html = "<p>" + (0..<400).map { "<b id=\($0)>" }.joined()
            + String(repeating: "<p>x", count: 5000)
        let parser = Parser.htmlParser().setMaxElements(10_000)
        assertIllegalArgument(try parser.parseInput(html, ""))
    }

    func testExactHtmlBoundaryAndParserReuse() throws {
        let html = "<html><head></head><body><p></p></body></html>" // 4 parsed elements: html, head, body, p (select("*") also includes #root)
        let parser = Parser.htmlParser().setMaxElements(4)
        let doc = try parser.parseInput(html, "")
        XCTAssertEqual(try doc.select("*").size(), 5)
        // Reusing the same parser resets the counter per parse.
        let doc2 = try parser.parseInput(html, "")
        XCTAssertEqual(try doc2.select("*").size(), 5)

        parser.setMaxElements(3)
        assertIllegalArgument(try parser.parseInput(html, ""))

        parser.setMaxElements(nil)
        XCTAssertNil(parser.getMaxElements())
        XCTAssertEqual(try parser.parseInput(html, "").select("*").size(), 5)
    }

    func testZeroLimitRejectsFirstElementAndNegativeClampsToZero() throws {
        let parser = Parser.htmlParser().setMaxElements(-5)
        XCTAssertEqual(parser.getMaxElements(), 0)
        assertIllegalArgument(try parser.parseInput("<p>hi</p>", ""))

        let xmlParser = Parser.xmlParser().setMaxElements(0)
        XCTAssertEqual(xmlParser.getMaxElements(), 0)
        assertIllegalArgument(try xmlParser.parseInput("<root/>", ""))
    }

    func testCountsVoidElementsForeignElementsAndAdoptionCopies() throws {
        let voidHtml = "<html><head></head><body>" + String(repeating: "<img>", count: 10) + "</body></html>"
        assertIllegalArgument(try Parser.htmlParser().setMaxElements(12).parseInput(voidHtml, ""))
        XCTAssertEqual(try Parser.htmlParser().setMaxElements(13).parseInput(voidHtml, "").select("img").size(), 10)

        let svgHtml = "<html><head></head><body><svg><g><rect/></g></svg></body></html>"
        // html, head, body, svg, g, rect = 6 elements
        assertIllegalArgument(try Parser.htmlParser().setMaxElements(5).parseInput(svgHtml, ""))
        XCTAssertEqual(try Parser.htmlParser().setMaxElements(6).parseInput(svgHtml, "").select("rect").size(), 1)

        // Adoption agency copies inner <a> and outer <b>.
        let misnested = "<b><a href=/x><p>1</b>2"
        let unlimited = try Parser.htmlParser().parseInput(misnested, "")
        let createdCount = try unlimited.select("*").size() - 1 // exclude #root
        XCTAssertEqual(try Parser.htmlParser().setMaxElements(createdCount).parseInput(misnested, "").select("*").size() - 1, createdCount)
        assertIllegalArgument(try Parser.htmlParser().setMaxElements(createdCount - 1).parseInput(misnested, ""))
    }

    func testCountsXmlOpenAndSelfClosingElements() throws {
        let xml = "<root><a/><b/></root>" // 3 parsed elements (select("*") also includes #root)
        let parser = Parser.xmlParser().setMaxElements(3)
        XCTAssertEqual(try parser.parseInput(xml, "").select("*").size(), 4)
        assertIllegalArgument(try parser.setMaxElements(2).parseInput(xml, ""))
    }
}
