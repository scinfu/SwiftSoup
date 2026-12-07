import Foundation
import XCTest
@testable import SwiftSoup

final class SelectorAndQueryComplexityTest: XCTestCase {
    func testDeepDescendantAndGeneralSiblingCombinatorsAvoidExponentialBlowup() throws {
        // Previously O(2^D) / O(N^k) without per-query StructuralEvaluator memoization.
        let depth = 60
        let deepHtml = String(repeating: "<div>", count: depth) + "x" + String(repeating: "</div>", count: depth)
        let deepDoc = try SwiftSoup.parse(deepHtml)

        let siblingCount = 150
        let sibHtml = "<section>" + String(repeating: "<span>a</span>", count: siblingCount) + "</section>"
        let sibDoc = try SwiftSoup.parse(sibHtml)

        let start = DispatchTime.now().uptimeNanoseconds
        let descMatches = try deepDoc.select("div div div div div div div div div div")
        let sibMatches = try sibDoc.select("span ~ span ~ span ~ span ~ span ~ span ~ span ~ span")
        let missDesc = try deepDoc.select("nonexistent div")
        let missSib = try sibDoc.select("nonexistent ~ span")
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(descMatches.size(), depth - 9)
        XCTAssertEqual(sibMatches.size(), siblingCount - 7)
        XCTAssertEqual(missDesc.size(), 0)
        XCTAssertEqual(missSib.size(), 0)
        XCTAssertLessThan(elapsed, 5, "Combinator queries took \(elapsed) s")
    }

    func testCompoundAndSiblingRelativeHasAreLinear() throws {
        let count = 3_000
        let nestedHtml = "<div>" + (0..<count).map { i in
            i == count - 1 ? "<section><p data-x='1'><b>hit</b></p></section>" : "<section><em>\(i)</em></section>"
        }.joined() + "</div>"
        let nestedDoc = try SwiftSoup.parse(nestedHtml)

        let sibCount = 4_000
        let sibHtml = "<ul>" + String(repeating: "<li>item</li>", count: sibCount) + "<li class='end'>last</li></ul>"
        let sibDoc = try SwiftSoup.parse(sibHtml)

        let start = DispatchTime.now().uptimeNanoseconds
        let compoundHas = try nestedDoc.select("section:has(p)")
        let attrHas = try nestedDoc.select(":has([data-x=1])")
        let orHas = try nestedDoc.select("section:has(p, b)")
        let nestedHas = try nestedDoc.select("div:has(section:has(b))")
        let adjSibHas = try sibDoc.select("li:has(+ .end)")
        let genSibHas = try sibDoc.select("li:has(~ .end)")
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(compoundHas.size(), 1)
        XCTAssertEqual(attrHas.size(), 5) // html, body, div, section, p
        XCTAssertEqual(orHas.size(), 1)
        XCTAssertEqual(nestedHas.size(), 1)
        XCTAssertEqual(adjSibHas.size(), 1)
        XCTAssertEqual(genSibHas.size(), sibCount)
        XCTAssertLessThan(elapsed, 10, ":has queries took \(elapsed) s")
    }

    func testPositionalSelectorsOnWideSiblingsAreLinear() throws {
        let count = 6_000
        let html = "<div>" + String(repeating: "<p>a</p>", count: count) + "<span>only</span></div>"
        let doc = try SwiftSoup.parse(html)

        let start = DispatchTime.now().uptimeNanoseconds
        XCTAssertEqual(try doc.select("div > :first-child").size(), 1)
        XCTAssertEqual(try doc.select("div > :nth-child(2n+1)").size(), count / 2 + 1)
        XCTAssertEqual(try doc.select("div > :nth-last-child(2)").size(), 1)
        XCTAssertEqual(try doc.select("div > p:nth-of-type(3n)").size(), count / 3)
        XCTAssertEqual(try doc.select("div > p:nth-last-of-type(2)").size(), 1)
        XCTAssertEqual(try doc.select("div > :only-of-type").size(), 1)
        XCTAssertEqual(try doc.select("div > :eq(3000)").size(), 1)
        XCTAssertEqual(try doc.select("div > :gt(\(count - 2))").size(), 2)
        XCTAssertEqual(try doc.select("div > :lt(3)").size(), 3)
        XCTAssertEqual(try doc.select(":root").size(), 1)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertLessThan(elapsed, 10, "Positional selectors took \(elapsed) s")
    }

    func testTokenQueueLongSelectorsCombiningMarksAndDeepNotAreLinear() throws {
        let longIdent = String(repeating: "a", count: 15_000)
        let longSelector = "div.\(longIdent)"
        let combiningList = (0..<2_000).map { "a\u{0301}\($0)" }.joined(separator: ",")
        let quotedList = "a[title=\"" + String(repeating: "x", count: 15_000) + "\"], b"
        let deepNot = String(repeating: ":not(", count: 80) + "span" + String(repeating: ")", count: 80)

        let start = DispatchTime.now().uptimeNanoseconds
        let eval1 = try QueryParser.parse(longSelector)
        let branches1 = TokenQueue(combiningList).consumeCssSelectorList()
        let branches2 = TokenQueue(quotedList).consumeCssSelectorList()
        let eval2 = try QueryParser.parse(deepNot)
        let eval2Cached = try QueryParser.parse(deepNot)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertFalse(eval1.toString().isEmpty)
        XCTAssertEqual(branches1.count, 2_000)
        XCTAssertEqual(branches2.count, 2)
        XCTAssertTrue(eval2 === eval2Cached, "Deep :not without Or should share immutable cache entry")
        XCTAssertLessThan(elapsed, 5, "TokenQueue / QueryParser took \(elapsed) s")
    }

    func testFastQueryPlanDescendantAndMultiRootSelectAreLinear() throws {
        // Trigger leftCount >> candidateCount (previously linearly scanned leftArray when candidates <= 16).
        let html = "<div>" + String(repeating: "<section><b>x</b></section>", count: 4_000)
            + "<section><em class='hit'>1</em><em class='hit'>2</em></section></div>"
        let doc = try SwiftSoup.parse(html)

        let deepHtml = String(repeating: "<div>", count: 250) + "leaf" + String(repeating: "</div>", count: 250)
        let deepDoc = try SwiftSoup.parse(deepHtml)

        let start = DispatchTime.now().uptimeNanoseconds
        let desc = try doc.select("section em")
        let deepDesc = try deepDoc.select("div div")
        let nestedMultiRoot = try doc.select("*").select("em")
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(desc.size(), 2)
        XCTAssertEqual(deepDesc.size(), 249)
        XCTAssertEqual(nestedMultiRoot.size(), 2)
        XCTAssertLessThan(elapsed, 10, "FastQueryPlan / multi-root select took \(elapsed) s")
    }

    func testDynamicAttributeValueCyclingAndManyTagQueriesAvoidThrashing() throws {
        let count = 2_000
        var html = "<div>"
        for i in 0..<count {
            html += "<p data-k\(i % 12)='v\(i)'>x</p>"
        }
        html += "</div>"
        let doc = try SwiftSoup.parse(html)

        let start = DispatchTime.now().uptimeNanoseconds
        for round in 0..<3 {
            for k in 0..<12 {
                let res = try doc.select("[data-k\(k)=v\(k)]")
                XCTAssertEqual(res.size(), 1, "round \(round) key \(k)")
            }
        }
        for t in 0..<40 {
            let res = try doc.getElementsByTag("custom-tag-\(t)")
            XCTAssertTrue(res.isEmpty)
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertLessThan(elapsed, 10, "Dynamic attr-value / tag queries took \(elapsed) s")
    }

    func testRegexHasMatchAndStringIndexOfAreLinear() throws {
        let bigText = String(repeating: "a", count: 30_000)
        let doc = try SwiftSoup.parse("<p>\(bigText)</p>")
        let hay = String(repeating: "a", count: 40_000) + "b"
        let needle = String(repeating: "a", count: 20_000) + "b"

        let start = DispatchTime.now().uptimeNanoseconds
        XCTAssertEqual(try doc.select("p:matches(\\w)").size(), 1)
        XCTAssertEqual(try doc.select("p:matchesOwn(\\w)").size(), 1)
        XCTAssertEqual(hay.indexOf(needle), 20_000)
        XCTAssertEqual(hay.indexOf(String(repeating: "a", count: 20_000) + "c"), -1)
        // Verify grapheme boundaries are still respected in String.indexOf.
        XCTAssertEqual("e\u{0301}x".indexOf("e"), -1)
        XCTAssertEqual("\r\nx".indexOf("\r"), -1)
        XCTAssertEqual("\r\nx".indexOf("\n"), -1)
        XCTAssertEqual("\r\nx".indexOf("x"), 1)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertLessThan(elapsed, 5, "Regex / indexOf took \(elapsed) s")
    }
}
