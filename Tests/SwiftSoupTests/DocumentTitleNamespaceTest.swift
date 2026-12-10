import XCTest
@testable import SwiftSoup

final class DocumentTitleNamespaceTest: XCTestCase {
    func testSvgTitleIsNotUsedAsTheHtmlDocumentTitle() throws {
        let doc = try SwiftSoup.parse("<svg><title id='graphic'>Graphic</title></svg>")

        XCTAssertEqual("", try doc.title())
        try doc.title("Page")

        XCTAssertEqual("Page", try doc.head()?.select("title").text())
        XCTAssertEqual("Graphic", try doc.getElementById("graphic")?.text())
    }

    func testHtmlTitleOutsideHeadIsUsedAfterForeignTitle() throws {
        let doc = try SwiftSoup.parse("<body><svg><title>icon</title></svg><title>page</title></body>")

        XCTAssertEqual("page", try doc.title())
        try doc.title("Updated")

        XCTAssertEqual("icon", try doc.select("svg title").text())
        XCTAssertEqual("Updated", try doc.getElementsByTag("title").array()
            .first { $0.namespace() == .html }?.text())
    }
}
