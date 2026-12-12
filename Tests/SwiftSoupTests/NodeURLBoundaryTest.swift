import XCTest
@testable import SwiftSoup

final class NodeURLBoundaryTest: XCTestCase {
    private let location = "https://site.example/docs/page.html"

    func testTemplateBaseDoesNotClaimDocumentBase() throws {
        for markup in [
            "<template><base href='https://draft.example/'></template>",
            "<template><template><base href='https://draft.example/'></template></template>"
        ] {
            let document = try SwiftSoup.parse(markup + "<base href='/live/'><a href='next'>Next</a>", location)
            XCTAssertEqual(document.location(), location)
            XCTAssertEqual(document.getBaseUri(), "https://site.example/live/")
            XCTAssertEqual(try document.select("a").attr("abs:href"), "https://site.example/live/next")
        }
    }

    func testRelativeBasesResolveTheirOwnHrefAgainstTheDocumentLocation() throws {
        let markup = "<base href='assets/'><base href='other/'><a href='page'>link</a>"
        let doc = try SwiftSoup.parse(markup, location)
        let bases = try doc.select("base")
        XCTAssertEqual(try bases.map { try $0.absUrl("href") },
                       ["https://site.example/docs/assets/", "https://site.example/docs/other/"])
        XCTAssertEqual(try bases.attr("ABS:HREF"), "https://site.example/docs/assets/")
        XCTAssertEqual(try bases.attr("href"), "assets/")
        XCTAssertEqual(try doc.select("a").attr("abs:href"), "https://site.example/docs/assets/page")
    }

    func testInvalidFirstBaseFallsBackToDocumentLocation() throws {
        for value in ["https://[", "data:text/plain,example", "JaVaScRiPt:void(0)"] {
            let markup = "<base target='_blank'><base href='\(value)'><base href='/later/'><a href='next'>Next</a>"
            let doc = try SwiftSoup.parse(markup, location)
            XCTAssertEqual(doc.getBaseUri(), location, value)
            XCTAssertEqual(try doc.select("a").attr("abs:href"), "https://site.example/docs/next", value)
        }
    }

    func testBodyFragmentCarriesTheParsedBaseIntoTheDocumentShell() throws {
        let markup = "<a href='before'>one</a><base href='assets/'><a href='after'>two</a>"
        let doc = try SwiftSoup.parseBodyFragment(markup, location)
        let expected = "https://site.example/docs/assets/"
        XCTAssertEqual(doc.location(), location)
        XCTAssertEqual(doc.getBaseUri(), expected)
        XCTAssertEqual(doc.body()?.getBaseUri(), expected)
        XCTAssertEqual(try doc.select("base").attr("abs:href"), expected)
        XCTAssertEqual(try doc.select("a").map { try $0.absUrl("href") }, [expected + "before", expected + "after"])
        let added = try doc.createElement("a").attr("href", "new")
        XCTAssertEqual(try added.absUrl("href"), expected + "new")
    }

    func testTemplateFragmentDoesNotChangeResolutionForSiblingNodes() throws {
        let doc = try SwiftSoup.parseBodyFragment(
            "<template><base href='/draft/'></template><img src='photo.jpg'>", location
        )
        XCTAssertEqual(doc.getBaseUri(), location)
        XCTAssertEqual(try doc.select("img").attr("abs:src"), "https://site.example/docs/photo.jpg")
    }

    func testExplicitBaseOverrideStillAppliesRecursively() throws {
        let doc = try SwiftSoup.parse("<base href='assets/'><a href='link'>link</a>", location)
        try doc.setBaseUri("https://new.example/")
        XCTAssertEqual(try doc.select("base").attr("abs:href"), "https://new.example/assets/")
        XCTAssertEqual(try doc.select("a").attr("abs:href"), "https://new.example/link")
    }

    func testReusedParserResetsTheFallbackURL() throws {
        let parser = Parser.htmlParser().settings(.preserveCase)
        _ = try parser.parseInput("<base href='assets/'>", location)
        let doc = try parser.parseInput("<BASE target='_blank'><BASE HREF='images/'><img src='a.png'>", "https://other.example/")
        XCTAssertEqual(doc.getBaseUri(), "https://other.example/images/")
        XCTAssertEqual(try doc.select("img").attr("abs:src"), "https://other.example/images/a.png")
        let copy = try XCTUnwrap(doc.copy() as? Document)
        XCTAssertEqual(try copy.select("base[href]").attr("abs:href"), "https://other.example/images/")
    }

    func testAbsentBaseURIResolvesAbsoluteAttributeWithoutCrashing() throws {
        let node = TextNode("text", nil)
        try node.attr("href", "https://example.test/path")
        XCTAssertEqual(try node.absUrl("href"), "https://example.test/path")
        XCTAssertEqual(try node.attr("abs:href"), "https://example.test/path")
        XCTAssertEqual(try node.absUrl(Array("href".utf8)), Array("https://example.test/path".utf8))
    }
    func testAbsentBaseURIDoesNotInventRelativeResolution() throws {
        let node = TextNode("text", nil)
        try node.attr("href", "relative")
        XCTAssertEqual(try node.absUrl("href"), "")
        XCTAssertEqual(try node.absUrl("missing"), "")
        XCTAssertThrowsError(try node.absUrl(""))
    }
    func testURLResolutionUsesPublicBaseByteProjection() throws {
        final class ProjectedBase: TextNode {
            override func getBaseUriUTF8() -> [UInt8] { Array("https://example.test/root/".utf8) }
        }
        let node = ProjectedBase("text", "https://backing.invalid/")
        try node.attr("href", "target")
        XCTAssertEqual(try node.absUrl("href"), "https://example.test/root/target")
    }
}
