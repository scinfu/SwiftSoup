import XCTest
import SwiftSoup

final class AttributeSelectorOperandTest: XCTestCase {
    func testPaddingAroundQuotedOperands() throws {
        let doc = try SwiftSoup.parse("<main><p id=hit title='Red Fox' lang=en-US><p id=other title=Blue></main>")
        for query in ["p[title = 'red fox' ]", "main p[title = \"Red Fox\" ]",
                      "p[title ^= 'Red' ]", "p[title $= 'Fox' ]", "p[title *= 'd F' ]",
                      "p[lang |= 'en' ]", "p[title != 'Blue' ]", "p[title=\u{c}'Red Fox'\u{c}]"] {
            XCTAssertEqual(try doc.select(query).array().map { $0.id() }, ["hit"], query)
            let evaluator = try QueryParser.parse(query)
            XCTAssertEqual(try CssSelector.select(evaluator, doc).array().map { $0.id() }, ["hit"], query)
        }
    }

    func testInequalityComplementsEqualityForPaddedAndMissingAttributes() throws {
        let doc = try SwiftSoup.parse("<p id=hit title=' Red '><p id=other title=Blue><p id=missing>")
        XCTAssertEqual(try doc.select("p[title=red]").array().map { $0.id() }, ["hit"])
        XCTAssertEqual(try doc.select("p[title!=red]").array().map { $0.id() }, ["other", "missing"])
        let hit = try XCTUnwrap(doc.getElementById("hit"))
        XCTAssertTrue(try hit.getElementsByAttributeValueNot("title", "red").isEmpty())
    }

    func testLiteralQuoteInDirectAttributeComparison() throws {
        let doc = try SwiftSoup.parse("<p title=\"'\">")
        let p = try XCTUnwrap(doc.select("p").first())
        XCTAssertTrue(try Evaluator.AttributeWithValue("title", "'").matches(doc, p))
    }

    func testTruncatedQuoteThrowsWithoutAffectingQuotedEmptyValues() throws {
        let doc = try SwiftSoup.parse("<p title=''><p>")
        XCTAssertEqual(try doc.select("p[title = '' ]").size(), 1)
        for query in ["p[title='", "p[title^=\"", "main p[title != 'unfinished]"] {
            XCTAssertThrowsError(try doc.select(query), query)
        }
    }
}
