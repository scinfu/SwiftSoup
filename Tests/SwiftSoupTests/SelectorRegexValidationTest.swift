import XCTest
import SwiftSoup

final class SelectorRegexValidationTest: XCTestCase {
    func testInvalidRegexThrowsEvenWhenThereAreNoCandidates() throws {
        let doc = try SwiftSoup.parse("<p title='red'>fox</p>")
        for query in ["p:matches([)", "p:matchesOwn(*)", "p[title~=*]", "aside:not(:matches(*))"] {
            XCTAssertThrowsError(try QueryParser.parse(query), query) { error in
                guard case Exception.Error(type: .SelectorParseException, Message: _) = error else {
                    return XCTFail("Unexpected error for \(query): \(error)")
                }
            }
            XCTAssertThrowsError(try doc.select(query), query)
        }
    }

    func testValidRegexKeepsFlagsAndEscapes() throws {
        let doc = try SwiftSoup.parse("<p title='A7'>fox 42</p><p title='B'>owl</p>")
        for query in [#"p:matches(\d+)"#, "p:matchesOwn((?i)FOX)", #"p[title~=^A\d$]"#] {
            XCTAssertEqual(try doc.select(query).text(), "fox 42", query)
        }
    }
}
