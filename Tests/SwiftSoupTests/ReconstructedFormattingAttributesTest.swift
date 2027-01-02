import Foundation
import XCTest
@testable import SwiftSoup

final class ReconstructedFormattingAttributesTest: XCTestCase {
    func testReconstructedCopiesDoNotShareAttributes() throws {
        let doc = try SwiftSoup.parse("<p><b title=a>One</p><p>Two</p><p>Three</p>")
        let bs = try doc.select("b").array()
        XCTAssertEqual(bs.count, 3)
        for b in bs {
            XCTAssertEqual(try b.attr("title"), "a")
            for attribute in try XCTUnwrap(b.getAttributes()).asList() {
                XCTAssertEqual(attribute.mutationOwners?.count, 1)
            }
        }
        for (index, b) in bs.enumerated() {
            for (other, otherB) in bs.enumerated() where other != index {
                XCTAssertFalse(b.getAttributes() === otherB.getAttributes())
                XCTAssertFalse(try XCTUnwrap(b.getAttributes()).asList().first
                               === XCTUnwrap(otherB.getAttributes()).asList().first)
            }
        }

        try XCTUnwrap(bs[1].getAttributes()).asList().first?.setValue(value: Array("b".utf8))
        XCTAssertEqual(try bs.map { try $0.attr("title") }, ["a", "b", "a"])
        XCTAssertEqual(try doc.select("b[title=a]").size(), 2)
        XCTAssertEqual(try doc.select("b[title=b]").size(), 1)
    }

    func testAdoptedCopyDoesNotShareAttributes() throws {
        let doc = try SwiftSoup.parse("<b title=a>One<p>Two</b>Three")
        let bs = try doc.select("b").array()
        XCTAssertEqual(bs.count, 2)
        for b in bs {
            XCTAssertEqual(try b.attr("title"), "a")
            for attribute in try XCTUnwrap(b.getAttributes()).asList() {
                XCTAssertEqual(attribute.mutationOwners?.count, 1)
            }
        }

        try XCTUnwrap(bs[1].getAttributes()).asList().first?.setValue(value: Array("b".utf8))
        XCTAssertEqual(try bs.map { try $0.attr("title") }, ["a", "b"])
    }

    func testCopiesOfElementsInsideTheClosedTagDoNotShareAttributes() throws {
        for tracksSource in [true, false] {
            let parser = Parser.htmlParser().settings(ParseSettings(false, false, tracksSource))
            let doc = try SwiftSoup.parse("<b><i title=a><p>One</b>Two", "", parser)
            let copies = try doc.select("i").array()
            XCTAssertEqual(try copies.map { try $0.attr("title") }, ["a", "a"])

            try copies[1].attr("title", "b")
            XCTAssertEqual(try copies.map { try $0.attr("title") }, ["a", "b"])
            XCTAssertEqual(try doc.select("i[title=b]").size(), 1)
        }
    }

    func testReconstructedAndAdoptedElementsAvoidEagerAttributeAndObserverAllocations() throws {
        let noAttrDoc = try SwiftSoup.parse("<p><b>One</p><p>Two</p><p>Three</p>")
        let noAttrBs = try noAttrDoc.select("b").array()
        XCTAssertEqual(noAttrBs.count, 3)
        for b in noAttrBs {
            XCTAssertNil(b.attributes)
        }

        let noAttrAdoptedDoc = try SwiftSoup.parse("<b>One<p>Two</b>Three")
        let noAttrAdoptedBs = try noAttrAdoptedDoc.select("b").array()
        XCTAssertEqual(noAttrAdoptedBs.count, 2)
        for b in noAttrAdoptedBs {
            XCTAssertNil(b.attributes)
        }

        let noRangeParser = Parser.htmlParser().settings(ParseSettings(false, false, false))
        let reconstructedDoc = try SwiftSoup.parse("<p><b title=\"a&amp;b\" hidden>One</p><p>Two</p>", "", noRangeParser)
        let reconstructedBs = try reconstructedDoc.select("b").array()
        XCTAssertEqual(reconstructedBs.count, 2)
        for b in reconstructedBs {
            let attrs = try XCTUnwrap(b.attributes)
            XCTAssertEqual(attrs.pendingAttributesCount, 0)
            for attribute in attrs.attributes {
                XCTAssertNil(attribute.mutationOwners)
            }
        }
        XCTAssertEqual(try reconstructedBs[0].attr("title"), "a&b")
        XCTAssertEqual(try reconstructedBs[1].attr("title"), "a&b")
        XCTAssertTrue(reconstructedBs[1].hasAttr("hidden"))
        try reconstructedBs[1].attr("title", "changed")
        XCTAssertEqual(try reconstructedBs[0].attr("title"), "a&b")
        XCTAssertEqual(try reconstructedBs[1].attr("title"), "changed")

        let adoptedDoc = try SwiftSoup.parse("<b title=c>Three<p>Four</b>Five", "", noRangeParser)
        let adoptedBs = try adoptedDoc.select("b").array()
        XCTAssertEqual(adoptedBs.count, 2)
        for b in adoptedBs {
            let attrs = try XCTUnwrap(b.attributes)
            XCTAssertEqual(attrs.pendingAttributesCount, 0)
            for attribute in attrs.attributes {
                XCTAssertNil(attribute.mutationOwners)
            }
        }
        XCTAssertEqual(try adoptedBs[0].attr("title"), "c")
        XCTAssertEqual(try adoptedBs[1].attr("title"), "c")
        try adoptedBs[1].attr("title", "updated")
        XCTAssertEqual(try adoptedBs[0].attr("title"), "c")
        XCTAssertEqual(try adoptedBs[1].attr("title"), "updated")
    }

    func testDeferredCloneKeepsOriginalAndCloneIndependent() throws {
        let doc = try SwiftSoup.parse("<p><b TITLE='one' hidden data-v='a&amp;b'>One</p><p>Two</p>", "", Parser.htmlParser().settings(ParseSettings.preserveCase))
        let bs = try doc.select("b").array()
        XCTAssertEqual(bs.count, 2)
        let firstAttrs = try XCTUnwrap(bs[0].attributes)
        let secondAttrs = try XCTUnwrap(bs[1].attributes)
        XCTAssertFalse(firstAttrs === secondAttrs)
        XCTAssertGreaterThan(firstAttrs.pendingAttributesCount, 0)
        XCTAssertGreaterThan(secondAttrs.pendingAttributesCount, 0)

        XCTAssertEqual(try bs[0].attr("title"), "one")
        XCTAssertEqual(try bs[1].attr("title"), "one")
        XCTAssertEqual(try bs[1].attr("data-v"), "a&b")
        XCTAssertTrue(bs[1].hasAttr("hidden"))

        try bs[1].attr("TITLE", "two")
        XCTAssertGreaterThan(firstAttrs.pendingAttributesCount, 0)
        XCTAssertEqual(secondAttrs.pendingAttributesCount, 0)
        XCTAssertEqual(try bs[0].attr("TITLE"), "one")
        XCTAssertEqual(try bs[1].attr("TITLE"), "two")
        XCTAssertEqual(try bs[0].outerHtml(), "<b TITLE=\"one\" hidden data-v=\"a&amp;b\">One</b>")
        XCTAssertEqual(try bs[1].outerHtml(), "<b TITLE=\"two\" hidden data-v=\"a&amp;b\">Two</b>")
        XCTAssertEqual(try doc.select("b[title=one]").size(), 1)
        XCTAssertEqual(try doc.select("b[title=two]").size(), 1)
    }

    func testReconstructedDuplicateAndLargeAttributeListsStayIndependent() throws {
        let duplicateDoc = try SwiftSoup.parse("<p><b TITLE=a title=b>One</p><p>Two</p>")
        let duplicateBs = try duplicateDoc.select("b").array()
        XCTAssertEqual(duplicateBs.count, 2)
        XCTAssertEqual(try duplicateBs[0].attr("title"), "a")
        XCTAssertEqual(try duplicateBs[1].attr("title"), "a")
        try duplicateBs[1].attr("title", "c")
        XCTAssertEqual(try duplicateBs[0].attr("title"), "a")
        XCTAssertEqual(try duplicateBs[1].attr("title"), "c")

        let manyAttrs = (0..<40).map { "data-k\($0)=\"v\($0)\"" }.joined(separator: " ")
        let largeDoc = try SwiftSoup.parse("<p><b \(manyAttrs)>One</p><p>Two</p><p>Three</p>")
        let largeBs = try largeDoc.select("b").array()
        XCTAssertEqual(largeBs.count, 3)
        for b in largeBs {
            XCTAssertEqual(try b.attr("data-k39"), "v39")
            XCTAssertTrue(try b.outerHtml().contains("data-k0=\"v0\""))
        }
        try largeBs[1].attr("data-k39", "edited")
        XCTAssertEqual(try largeBs[0].attr("data-k39"), "v39")
        XCTAssertEqual(try largeBs[1].attr("data-k39"), "edited")
        XCTAssertEqual(try largeBs[2].attr("data-k39"), "v39")
    }

    func testFormattingElementsWithAttributesLeftOpenAcrossManyParagraphs() throws {
        let paragraphs = 20_000
        let onePerParagraph = "<p><b title=a></p>" + String(repeating: "<p>x</p>", count: paragraphs)
        let openers = 100
        let manyPerParagraph = "<p>" + (0..<openers).map { "<b id=\($0)>" }.joined() + "</p>"
            + String(repeating: "<p>x</p>", count: 1_000)

        let start = DispatchTime.now().uptimeNanoseconds
        let first = try SwiftSoup.parse(onePerParagraph)
        let second = try SwiftSoup.parse(manyPerParagraph)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(try first.select("b[title=a]").size(), paragraphs + 1)
        XCTAssertEqual(try second.select("b[id=99]").size(), 1_001)
        XCTAssertLessThan(elapsed, 30, "parsing took \(elapsed) s")
    }
}
