import XCTest
@testable import SwiftSoup

final class XmlDeclarationSerializationTest: XCTestCase {
    func testWholeDeclarationPreservesEmptyBooleanAttributes() throws {
        let doc = try SwiftSoup.parseXML("<?xml version='1.0' disabled=''?><root />")
        let declaration = try XCTUnwrap(doc.childNode(0) as? XmlDeclaration)

        XCTAssertEqual(try declaration.getWholeDeclaration(), "version=\"1.0\" disabled=\"\"")
    }
}
