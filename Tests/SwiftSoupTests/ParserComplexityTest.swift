import Foundation
import XCTest
@testable import SwiftSoup

final class ParserComplexityTest: XCTestCase {
    func testRcdataRepeatedLessThanAlphaParsesLinearly() throws {
        // Previously O(N^2) because RcdataLessthanSign rescanned to </title> or </textarea> on every `<a`.
        let repeated = String(repeating: "<a", count: 30_000)
        let titleHtml = "<title>\(repeated)</title><p>after</p>"
        let textareaHtml = "<textarea>\(repeated)</textarea><p>after</p>"
        let falsePrefixHtml = "<title>\(repeated)</titlex\(repeated)</title><p>after</p>"
        let unclosedWithFalsePrefix = "<title>\(repeated)</titlex<p>after</p>"

        let start = DispatchTime.now().uptimeNanoseconds
        let titleDoc = try SwiftSoup.parse(titleHtml)
        let textareaDoc = try SwiftSoup.parse(textareaHtml)
        let falsePrefixDoc = try SwiftSoup.parse(falsePrefixHtml)
        let unclosedDoc = try SwiftSoup.parse(unclosedWithFalsePrefix)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(try titleDoc.title(), repeated)
        XCTAssertEqual(try titleDoc.select("p").text(), "after")
        XCTAssertEqual(try textareaDoc.select("textarea").text(), repeated)
        XCTAssertEqual(try textareaDoc.select("p").text(), "after")
        XCTAssertEqual(try falsePrefixDoc.title(), "\(repeated)</titlex\(repeated)")
        XCTAssertEqual(try falsePrefixDoc.select("p").text(), "after")
        XCTAssertEqual(try unclosedDoc.title(), "\(repeated)</titlex")
        XCTAssertEqual(try unclosedDoc.select("p").text(), "after")
        XCTAssertLessThan(elapsed, 10, "RCDATA parsing took \(elapsed) s")
    }

    func testAdoptionAgencyWideFurthestBlockParsesLinearly() throws {
        // Previously O(M^2) because moving furthestBlock children forward removed index 0 each time.
        let count = 20_000
        let html = "<b><div>" + String(repeating: "<br>", count: count) + "</b>"

        let start = DispatchTime.now().uptimeNanoseconds
        let doc = try SwiftSoup.parse(html)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        let div = try XCTUnwrap(doc.select("div").first())
        let adoptedB = try XCTUnwrap(div.children().first())
        XCTAssertEqual(adoptedB.tagName(), "b")
        XCTAssertEqual(adoptedB.childNodes.count, count)
        for index in [0, count / 2, count - 1] {
            XCTAssertEqual(adoptedB.childNode(index).siblingIndex, index)
            XCTAssertTrue(adoptedB.childNode(index).parentNode === adoptedB)
        }
        XCTAssertLessThan(elapsed, 10, "Adoption agency took \(elapsed) s")
    }

    func testAdoptionAgencyInFragmentUpdatesSourceAndQueryState() throws {
        let context = try Element(Tag.valueOf("div"), "")
        let nodes = try Parser.parseFragment("<b><p><span>a</span><span>b</span></b>", context, [])
        let wrapper = try Element(Tag.valueOf("div"), "")
        try wrapper.addChildren(nodes)
        XCTAssertEqual(try wrapper.select("p > b > span").size(), 2)
        let p = try XCTUnwrap(wrapper.select("p").first())
        let b = try XCTUnwrap(p.children().first())
        XCTAssertEqual(b.tagName(), "b")
        XCTAssertEqual(b.childNodes.count, 2)
        XCTAssertEqual(b.childNode(0).siblingIndex, 0)
        XCTAssertEqual(b.childNode(1).siblingIndex, 1)
    }

    func testIsSameFormattingElementAvoidsPrematureMaterialization() throws {
        let attrs = (0..<2_000).map { "a\($0)=1" }.joined(separator: " ")
        let html = "<b \(attrs)>" + String(repeating: "<b>", count: 500) + "x"
        let doc = try SwiftSoup.parse(html)
        let firstB = try XCTUnwrap(doc.select("b").first())
        let firstAttrs = try XCTUnwrap(firstB.attributes)
        XCTAssertEqual(firstAttrs.pendingAttributesCount, 2_000)
        XCTAssertTrue(firstAttrs.attributes.isEmpty)
        let bs = try doc.select("b").array()
        XCTAssertEqual(bs.count, 501)
        XCTAssertNil(bs[1].attributes)
    }

    func testLinearTimeSubstringSearchInCharacterReaderAndStringUtil() throws {
        let hay = String(repeating: "a", count: 40_000) + "b"
        let needle = String(repeating: "a", count: 20_000) + "b"
        let missingNeedle = String(repeating: "a", count: 20_000) + "c"

        let start = DispatchTime.now().uptimeNanoseconds
        let reader = CharacterReader(hay)
        XCTAssertEqual(reader.nextIndexOf(needle.utf8Array), 20_000)
        XCTAssertNil(reader.nextIndexOf(missingNeedle.utf8Array))
        XCTAssertTrue(reader.containsIgnoreCase(needle.uppercased()))
        XCTAssertFalse(reader.containsIgnoreCase(missingNeedle.uppercased()))

        XCTAssertTrue(StringUtil.containsLowercaseAscii(hay.utf8Array, needle.utf8Array))
        XCTAssertFalse(StringUtil.containsLowercaseAscii(hay.utf8Array, missingNeedle.utf8Array))
        XCTAssertTrue(StringUtil.containsIgnoreCaseAscii(ByteSlice.fromArray(hay.utf8Array), needle.uppercased().utf8Array))
        XCTAssertFalse(StringUtil.containsIgnoreCaseAscii(ByteSlice.fromArray(hay.utf8Array), missingNeedle.uppercased().utf8Array))
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertLessThan(elapsed, 5, "Substring search took \(elapsed) s")
    }
}
