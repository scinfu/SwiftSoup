import Foundation
import XCTest
@testable import SwiftSoup

final class ParserStackAndXmlComplexityTest: XCTestCase {
    func testDeepValidHtmlHeadingParagraphListTableAndUnknownTagScopesParseLinearly() throws {
        let depth = 300
        let count = 5_000
        let openDivs = String(repeating: "<div>", count: depth)
        let closeDivs = String(repeating: "</div>", count: depth)

        // Tests generateImpliedEndTags (no spurious dirty-root storm on closed h1/p),
        // inButtonScopePFast under unknown tag <main>, li/dd/dt O(1) scan, resetInsertionMode O(1),
        // reconstructFormattingElements O(1) onStack, anyOtherEndTag O(1) miss, and TextNode.appendSlice.
        let html = "<!DOCTYPE html><html><head></head><body><main><b>\(openDivs)"
            + String(repeating: "<h1>x</h1><p>y</p><li>z</li><table></table><br>a<td></nonexistent>", count: count / 5)
            + "\(closeDivs)</b></main></body></html>"

        let start = DispatchTime.now().uptimeNanoseconds
        let doc = try SwiftSoup.parse(html)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(try doc.select("h1").size(), count / 5)
        XCTAssertEqual(try doc.select("p").size(), count / 5)
        XCTAssertEqual(try doc.select("li").size(), count / 5)
        XCTAssertEqual(try doc.select("table").size(), count / 5)
        XCTAssertLessThan(elapsed, 10, "Deep valid HTML parse took \(elapsed) s")
    }

    func testClosedHeadingsAndParagraphsDoNotTriggerDirtySourceRootStorm() throws {
        let count = 3_000
        let html = "<html><head></head><body>"
            + String(repeating: "<h1>a</h1><p>b</p>", count: count)
            + "</body></html>"
        let start = DispatchTime.now().uptimeNanoseconds
        let doc = try SwiftSoup.parse(html)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        let dirtyRoots = doc.currentDirtySourceRoots()
        XCTAssertLessThanOrEqual(dirtyRoots.count, 1, "Valid closed <h1>/<p> should not register per-element dirty roots: \(dirtyRoots.count)")
        XCTAssertFalse(try XCTUnwrap(doc.select("h1").first()).sourceRangeDirty)
        XCTAssertFalse(try XCTUnwrap(doc.select("p").first()).sourceRangeDirty)
        XCTAssertEqual(try doc.select("h1").size(), count)
        XCTAssertEqual(try doc.select("p").size(), count)
        XCTAssertLessThan(elapsed, 10, "Parsing \(count) h1/p pairs took \(elapsed) s")
    }

    func testActiveFormattingElementsMissLookupIsLinear() throws {
        let openFormatting = (1...300).map { "<b id=\"b\($0)\">" }.joined()
        let strayCloses = String(repeating: "</a>", count: 10_000)
        let html = "<html><body>\(openFormatting)\(strayCloses)text</body></html>"

        let start = DispatchTime.now().uptimeNanoseconds
        let doc = try SwiftSoup.parse(html)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(try doc.select("b").size(), 300)
        XCTAssertLessThan(elapsed, 10, "Active formatting miss lookups took \(elapsed) s")
    }

    func testXmlUnmatchedEndTagsAndNestedXmlFragmentsAreLinear() throws {
        let depth = 300
        let unmatched = String(repeating: "<a>", count: depth)
            + String(repeating: "</missing>", count: 20_000)
            + String(repeating: "</a>", count: depth)
        let frag = String(repeating: "<a>", count: depth)
            + String(repeating: "x<b/>", count: 4_000)
            + String(repeating: "</a>", count: depth)

        let start = DispatchTime.now().uptimeNanoseconds
        let doc = try SwiftSoup.parse(unmatched, "", Parser.xmlParser())
        let fragNodes = try Parser.parseXmlFragment(frag, "")
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(try doc.select("a").size(), depth)
        XCTAssertEqual(fragNodes.count, 1)
        XCTAssertLessThan(elapsed, 10, "XML unmatched end tags / fragment parse took \(elapsed) s")
    }

    func testCharacterReaderUnconsumeInvalidUtf8AndNextIndexOfStringAreLinear() {
        let count = 20_000
        let invalidBytes: [UInt8] = [0x61] + Array(repeating: UInt8(0x80), count: count)
        let r1 = CharacterReader(invalidBytes)
        r1.pos = count + 1

        let text = String(repeating: "ab", count: count)
        let r2 = CharacterReader(text)

        let start = DispatchTime.now().uptimeNanoseconds
        for _ in 0..<count {
            r1.unconsume()
        }
        var foundCount = 0
        while r2.nextIndexOf("b") != nil {
            foundCount += 1
            r2.advance()
            r2.advance()
            if foundCount >= 2_000 { break }
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(r1.pos, 1)
        XCTAssertEqual(foundCount, 2_000)
        XCTAssertLessThan(elapsed, 5, "CharacterReader unconsume / nextIndexOf took \(elapsed) s")
    }

    func testStreamReaderLongLineAndManyShortLinesAreLinear() throws {
        let tmpUrl = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("swiftsoup-stream-reader-\(UUID().uuidString).txt")
        defer { try? FileManager.default.removeItem(at: tmpUrl) }

        let longLine = String(repeating: "x", count: 200_000)
        let shortLines = String(repeating: "a\n", count: 50_000)
        try (longLine + "\n" + shortLines + "tail").write(to: tmpUrl, atomically: true, encoding: .utf8)

        let reader = try XCTUnwrap(StreamReader(path: tmpUrl.path))
        let start = DispatchTime.now().uptimeNanoseconds
        let first = reader.nextLine()
        var shortCount = 0
        var last: String? = nil
        while let line = reader.nextLine() {
            last = line
            shortCount += 1
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(first?.count, 200_000)
        XCTAssertEqual(shortCount, 50_001)
        XCTAssertEqual(last, "tail")
        XCTAssertLessThan(elapsed, 5, "StreamReader took \(elapsed) s")
    }

    func testPreserveCaseStackTrackingAndXmlExternalStackMutationAreSafe() throws {
        // ParseSettings.preserveCase must disable lowercase-only TagId stack tracking so
        // uppercase known tags (e.g. <DIV>) are found by exact case-sensitive stack lookups.
        let parser = Parser.htmlParser().settings(ParseSettings.preserveCase)
        _ = try parser.parseInput("<DIV><P>hello</P></DIV>", "")
        let tb = parser.getTreeBuilder() as! HtmlTreeBuilder
        let upperDiv = Element(try Tag.valueOf("DIV", ParseSettings.preserveCase), "")
        tb.stack.append(upperDiv)
        XCTAssertTrue(tb.getFromStack("DIV") === upperDiv)
        XCTAssertTrue(try tb.inScope("DIV"))
        tb.popStackToClose("DIV".utf8Array)
        XCTAssertFalse(tb.onStack(upperDiv))

        // XmlTreeBuilder must fall back safely if external code mutates `stack` keeping count equal.
        let xmlBuilder = XmlTreeBuilder()
        xmlBuilder.initialiseParse([], [], .noTracking(), .preserveCase)
        let root = Element(try Tag.valueOf("root", ParseSettings.preserveCase), "")
        let childA = Element(try Tag.valueOf("a", ParseSettings.preserveCase), "")
        let childB = Element(try Tag.valueOf("b", ParseSettings.preserveCase), "")
        xmlBuilder.stack = [root, childA]
        // Replace top element keeping count identical, then close "b".
        xmlBuilder.stack[1] = childB
        _ = try xmlBuilder.processEndTag("b")
        XCTAssertEqual(xmlBuilder.stack.count, 1)
    }
}
