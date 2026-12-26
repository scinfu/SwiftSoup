import XCTest
// Not @testable: this must compile with the public API only.
import SwiftSoup

final class WhitelistPublicInitTest: XCTestCase {
    func testReadmeExampleWithEmptyWhitelist() throws {
        let dirtyHtml = #"<p style="color:red; position:absolute">Styled text</p>"#
        let whitelist = try Whitelist()
            .addTags("p")
            .addAttributes("p", "style")
            .addCSSProperties("p", "color")
        let cleanHtml = try SwiftSoup.clean(dirtyHtml, whitelist)
        XCTAssertEqual(#"<p style="color:red">Styled text</p>"#, cleanHtml)
    }
}
