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

    func testEditingAndRemovingBaseRefreshesLinksAndCachedSelectors() throws {
        let doc = try SwiftSoup.parse("<base href='one/'><base href='two/'><a href='x'>link</a>", location)
        let body = try XCTUnwrap(doc.body())
        let link = try XCTUnwrap(body.select("a").first())
        let first = try XCTUnwrap(doc.select("base").first())
        let query = "a[abs:href^=https://site.example/docs/one/]"
        for _ in 0..<4 { XCTAssertEqual(try body.select(query).size(), 1) }
        let href = try XCTUnwrap(first.getAttributes()?.asList().first)
        _ = href.setValue(value: Array("other/".utf8))
        XCTAssertTrue(try body.select(query).isEmpty())
        XCTAssertEqual(try link.absUrl("href"), "https://site.example/docs/other/x")
        XCTAssertEqual(try doc.createElement("img").getBaseUri(), "https://site.example/docs/other/")
        try first.attr("href", "https://[")
        XCTAssertEqual(doc.getBaseUri(), location)
        try first.removeAttr("href")
        XCTAssertEqual(try link.absUrl("href"), "https://site.example/docs/two/x")
        try first.attr("href", "first/")
        XCTAssertEqual(try link.absUrl("href"), "https://site.example/docs/first/x")
        try doc.select("base").remove()
        XCTAssertEqual(try link.absUrl("href"), "https://site.example/docs/x")
    }

    func testAdoptedLinksInheritTheirDestinationBase() throws {
        for prefix in ["", "<base href='/live/'>"] {
            let source = try SwiftSoup.parse("<a href='one'>a</a><section><a href='two'>b</a></section>", location)
            let target = try SwiftSoup.parse(prefix + "<main></main>", "https://target.example/docs/")
            let host = try XCTUnwrap(target.select("main").first())
            let link = try XCTUnwrap(source.select("a").first())
            let section = try XCTUnwrap(source.select("section").first())
            let expected = prefix.isEmpty ? "https://target.example/docs/" : "https://target.example/live/"
            try host.appendChild(link)
            XCTAssertEqual(try link.absUrl("href"), expected + "one")
            try host.appendChild(section)
            XCTAssertEqual(try section.select("a").attr("abs:href"), expected + "two")
            try host.appendChild(try source.createElement("a").attr("href", "three"))
            XCTAssertEqual(try host.children().last()?.absUrl("href"), expected + "three")
        }
    }

    func testAdoptionRespectsExplicitOverridesOnParentAndChild() throws {
        let target = try SwiftSoup.parse("<main></main>", location)
        let host = try XCTUnwrap(target.select("main").first())
        try host.setBaseUri("https://parent.example/")
        let source = try SwiftSoup.parse("<a href='x'></a><a href='y'></a>", "https://source.example/")
        let links = try source.select("a").array()
        try links[1].setBaseUri("https://child.example/")
        try host.insertChildren(0, links)
        XCTAssertEqual(try links[0].absUrl("href"), "https://parent.example/x")
        XCTAssertEqual(try links[1].absUrl("href"), "https://child.example/y")
    }

    func testMovingBaseBetweenDocumentsAndTemplateUsesEachOriginalLocation() throws {
        let source = try SwiftSoup.parse("<base href='images/'><a href='a'>a</a>", location)
        let target = try SwiftSoup.parse("<base href='/old/'><template></template><a href='b'>b</a>", "https://other.example/page")
        let base = try XCTUnwrap(source.select("base").first())
        try target.head()?.prependChild(base)
        XCTAssertEqual(source.getBaseUri(), location)
        XCTAssertEqual(try base.absUrl("href"), "https://other.example/images/")
        XCTAssertEqual(try target.select("a").attr("abs:href"), "https://other.example/images/b")
        try target.select("template").first()?.appendChild(base)
        XCTAssertEqual(try target.select("a").attr("abs:href"), "https://other.example/old/b")
    }

    func testBaseInsertionAndRenameRespectSubtreeOverridesAndCopies() throws {
        let doc = try SwiftSoup.parse("<main><a href='x'>x</a></main><img src='y'>", location)
        try doc.select("main").first()?.setBaseUri("https://fixed.example/")
        try doc.head()?.append("<base href='assets/'>")
        let copy = try XCTUnwrap(doc.copy() as? Document)
        XCTAssertEqual(try copy.select("img").attr("abs:src"), "https://site.example/docs/assets/y")
        try copy.select("base").first()?.tagName("meta")
        XCTAssertEqual(copy.getBaseUri(), location)
        XCTAssertEqual(try doc.select("img").attr("abs:src"), "https://site.example/docs/assets/y")
        XCTAssertEqual(try doc.select("a").attr("abs:href"), "https://fixed.example/x")
        try doc.setBaseUri("https://manual.example/")
        try doc.select("base").first()?.attr("href", "/different/")
        XCTAssertEqual(try doc.select("img").attr("abs:src"), "https://manual.example/y")
    }

    func testForeignAndXMLBasesDoNotAffectLinksAfterEdits() throws {
        let html = try SwiftSoup.parse("<svg><base href='/svg/'/></svg><a href='x'>link</a>", location)
        let xml = try SwiftSoup.parseXML("<root><base href='/xml/'/><a href='x'/></root>", location)
        for doc in [html, xml] {
            try doc.select("base").first()?.attr("href", "/edited/")
            XCTAssertEqual(try doc.select("a").attr("abs:href"), "https://site.example/docs/x")
        }
    }

    func testSiblingsOfBaseUseParentURL() throws {
        let doc = try SwiftSoup.parse("<base href='assets/'><base href='b/'><base href='c/'>", location)
        let bases = try doc.select("base")
        try bases.first()?.after("<link href='single.css'>")
        XCTAssertEqual(try doc.select("link").attr("abs:href"), "https://site.example/docs/assets/single.css")
        try bases.after("<link href='sheet.css'>")
        let urls = try doc.select("link[href=sheet.css]").map { try $0.absUrl("href") }
        XCTAssertEqual(urls, Array(repeating: "https://site.example/docs/assets/sheet.css", count: 3))
    }

    func testRetainedLinkInheritsPendingBaseEditWhenDocumentIsReleased() throws {
        var doc: Document? = try SwiftSoup.parse("<base href='one/'><a href='x'>x</a>", location)
        let link = try XCTUnwrap(doc?.select("a").first())
        try doc?.select("base").attr("href", "two/")
        doc = nil
        XCTAssertEqual(try link.absUrl("href"), "https://site.example/docs/two/x")
    }

    func testMutationFragmentUsesTheDestinationBase() throws {
        let doc = try SwiftSoup.parse("<base href='/live/'>", location)
        let body = try XCTUnwrap(doc.body())
        try body.append("<base href='other/'><a href='x'>x</a>")
        XCTAssertEqual(try body.select("a").attr("abs:href"), "https://site.example/live/x")
        try doc.setBaseUri("https://manual.example/")
        try body.html("<base href='assets/'><img src='y'>")
        XCTAssertEqual(try body.select("img").attr("abs:src"), "https://manual.example/y")
    }

    func testCopiesAndDetachedLinksKeepTheLastInheritedURL() throws {
        let doc = try SwiftSoup.parseBodyFragment("<base href='one/'><a href='x'>x</a>", "  " + location + "  ")
        let base = try XCTUnwrap(doc.select("base").first())
        let link = try XCTUnwrap(doc.select("a").first())
        try base.attr("href", "two/")
        let copy = try XCTUnwrap(link.copy() as? Element)
        XCTAssertEqual(try copy.absUrl("href"), "https://site.example/docs/two/x")
        try base.attr("href", "three/")
        try link.remove()
        XCTAssertEqual(try link.absUrl("href"), "https://site.example/docs/three/x")
        XCTAssertEqual(doc.getBaseUri(), "https://site.example/docs/three/")
    }

    func testIgnoredWhitespaceAndControlsInURLs() throws {
        for (value, expected) in [
            (" next.html ", "https://site.example/docs/next.html"),
            ("\n\t/x\r\n", "https://site.example/x"),
            (" https://other.example/a ", "https://other.example/a"),
            ("\u{01}next.html\u{1F}", "https://site.example/docs/next.html"),
            ("long/\r\n\tpath.html", "https://site.example/docs/long/path.html"),
            ("java\nscript:void(0)", "javascript:void(0)"),
            (" ", location)
        ] {
            let link = try SwiftSoup.parse("<a>x</a>", location).select("a").first()!
            try link.attr("href", value)
            XCTAssertEqual(try link.absUrl("href"), expected, value.debugDescription)
            XCTAssertEqual(try link.attr("abs:href"), expected, value.debugDescription)
            XCTAssertEqual(try link.attr("href"), value)
        }
    }

    func testPaddedBaseHrefSetsTheBase() throws {
        for value in [" https://other.example/a/ ", "\nhttps://other.example/\na/"] {
            let doc = try SwiftSoup.parse("<base href='\(value)'><a href='next'>Next</a>", location)
            XCTAssertEqual(try doc.select("a").attr("abs:href"), "https://other.example/a/next", value.debugDescription)
        }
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
