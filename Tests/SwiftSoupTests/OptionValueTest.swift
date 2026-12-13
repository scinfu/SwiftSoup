import XCTest
@testable import SwiftSoup

final class OptionValueTest: XCTestCase {
    func testOptionValueFallsBackToTextOnlyWhenValueAttributeIsAbsent() throws {
        let doc = try SwiftSoup.parse("<select><option>Choose one</option><option value=''>Explicit empty</option><option value='x'>Label</option></select>")
        let options = try doc.select("option")

        XCTAssertEqual("Choose one", try options.get(0).val())
        XCTAssertEqual("", try options.get(1).val())
        XCTAssertEqual("x", try options.get(2).val())
    }

    func testSettingOptionValueWritesTheValueAttribute() throws {
        let doc = try SwiftSoup.parse("<select><option>Original label</option></select>")
        let option = try XCTUnwrap(doc.select("option").first())

        try option.val("submitted")

        XCTAssertEqual("submitted", try option.val())
        XCTAssertEqual("submitted", try option.attr("value"))
        XCTAssertEqual("Original label", try option.text())
    }

    func testOptionValueNormalizesWhitespaceAndHandlesMixedCase() throws {
        let option = try Document("").createElement("OPTION")
        try option.text("  Choose   one \n ")
        XCTAssertEqual("Choose one", try option.val())

        try option.attr("VALUE", "")
        XCTAssertEqual("", try option.val())
    }
}
