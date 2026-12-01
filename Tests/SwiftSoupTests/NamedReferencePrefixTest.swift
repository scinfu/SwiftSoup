import XCTest
import SwiftSoup

final class NamedReferencePrefixTest: XCTestCase {
    func testLegacyPrefixInTextAndRcdata() throws {
        let input = "&notit; &notin; &copycat &frac12cup &amp日本 &copy=value &amp&copy; &CounterClockwiseContourIntegral; &bogus;"
        let expected = "¬it; ∉ ©cat ½cup &日本 ©=value &© ∳ &bogus;"
        XCTAssertEqual(try Entities.unescape(input), expected)
        let doc = try SwiftSoup.parse("<p>\(input)</p><textarea>\(input)</textarea>")
        XCTAssertEqual(try doc.select("p").text(), expected)
        XCTAssertEqual(try doc.select("textarea").text(), expected)
    }

    func testAttributeExceptionUsesTheCharacterAfterTheMatchedName() throws {
        let input = "&notit; &notin; &copy2 &amp=x &copy-tail &amp_tail &copy日本 &amp&copy; &copy-key=value &amp;tail"
        let expected = "&notit; ∉ &copy2 &amp=x ©-tail &_tail ©日本 &© ©-key=value &tail"
        XCTAssertEqual(try Entities.unescape(string: input, strict: true), expected)
        let doc = try SwiftSoup.parse("<a title='\(input)' data-value=&copy-tail></a>")
        let link = try XCTUnwrap(doc.select("a").first())
        XCTAssertEqual(try link.attr("title"), expected)
        XCTAssertEqual(try link.attr("data-value"), "©-tail")
    }

    func testUnknownSuffixIsLeftForTheNextToken() throws {
        let suffix = String(repeating: "a", count: 128)
        XCTAssertEqual(try Entities.unescape("&copy" + suffix + "&lt;"), "©" + suffix + "<")
        XCTAssertEqual(try Entities.unescape("&CounterClockwiseContourIntegral"), "&CounterClockwiseContourIntegral")
        XCTAssertEqual(try SwiftSoup.parseXML("<r>&notit;</r>").select("r").text(), "&notit;")
    }
}
