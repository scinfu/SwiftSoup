import Foundation
import XCTest
@testable import SwiftSoup

final class DomMutationAndSerializationComplexityTest: XCTestCase {
    func testBatchAddChildrenPrependAndMoveAreLinear() throws {
        let count = 5_000
        let container = try Element(Tag.valueOf("div"), "")
        let initial = try (0..<count).map { try Element(Tag.valueOf("span"), "").attr("id", "a\($0)") }
        let prepended = try (0..<count).map { try Element(Tag.valueOf("em"), "").attr("id", "b\($0)") }

        let start = DispatchTime.now().uptimeNanoseconds
        try container.addChildren(initial)
        try container.addChildren(0, prepended)
        let target = try Element(Tag.valueOf("section"), "")
        try target.addChildren(container.getChildNodes())
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertTrue(container.childNodes.isEmpty)
        XCTAssertEqual(target.childNodes.count, count * 2)
        XCTAssertEqual((target.childNode(0) as? Element)?.id(), "b0")
        XCTAssertEqual((target.childNode(count) as? Element)?.id(), "a0")
        XCTAssertEqual(target.childNode(count * 2 - 1).siblingIndex, count * 2 - 1)
        XCTAssertLessThan(elapsed, 10, "Batch addChildren took \(elapsed) s")
    }

    func testElementsUnwrapBeforeAfterAndParentsAreLinear() throws {
        let count = 4_000
        let html = "<div>" + (0..<count).map { "<span><b>\($0)</b></span>" }.joined() + "</div>"
        let doc = try SwiftSoup.parse(html)

        let start = DispatchTime.now().uptimeNanoseconds
        try doc.select("span").before("<i></i>")
        try doc.select("span").after("<u></u>")
        try doc.select("span").unwrap()
        let deepParents = try doc.select("b").parents()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(try doc.select("span").size(), 0)
        XCTAssertEqual(try doc.select("i").size(), count)
        XCTAssertEqual(try doc.select("u").size(), count)
        XCTAssertEqual(try doc.select("b").size(), count)
        XCTAssertEqual(deepParents.array().map { $0.tagName() }, ["div", "body", "html"])
        let div = try XCTUnwrap(doc.select("div").first())
        for idx in [0, div.childNodes.count / 2, div.childNodes.count - 1] {
            XCTAssertEqual(div.childNode(idx).siblingIndex, idx)
        }
        XCTAssertLessThan(elapsed, 10, "Elements batch unwrap/before/after/parents took \(elapsed) s")
    }

    func testCssSelectorOnDeepChainIsLinearAndDoesNotBuildAncestorQueryIndexes() throws {
        let depth = 400
        let doc = Document("")
        let tag = try Tag.valueOf("div")
        var current: Element = doc
        for _ in 0..<depth {
            let next = Element(tag, "")
            try current.appendChild(next)
            current = next
        }
        let leaf = current

        let start = DispatchTime.now().uptimeNanoseconds
        let selector = try leaf.cssSelector()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertTrue(selector.hasPrefix(":root > div > div"))
        XCTAssertTrue(try doc.select(selector).first() === leaf)
        // Ancestors should not have had tag query indexes allocated during cssSelector().
        var ancestor = leaf.parent()
        var checked = 0
        while let el = ancestor, el !== doc {
            XCTAssertNil(el.normalizedTagNameIndex)
            checked += 1
            ancestor = el.parent()
        }
        XCTAssertEqual(checked, depth - 1)
        XCTAssertLessThan(elapsed, 5, "Deep cssSelector() took \(elapsed) s")
    }

    func testOuterHtmlAndOwnTextOnDeepTreeAreLinear() throws {
        let depth = 500
        let doc = try SwiftSoup.parse(
            String(repeating: "<span>", count: depth) + "leaf" + String(repeating: "</span>", count: depth)
        )
        let leafSpan = try XCTUnwrap(doc.select("span").last())
        for i in 0..<500 {
            try leafSpan.appendChild(TextNode(" t\(i)", ""))
        }

        let start = DispatchTime.now().uptimeNanoseconds
        let own = leafSpan.ownText()
        let prettyHtml = try doc.outerHtml()
        doc.outputSettings().prettyPrint(pretty: false)
        let compactHtml = try doc.outerHtml()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertTrue(own.hasPrefix("leaf t0"))
        XCTAssertTrue(prettyHtml.contains("leaf"))
        XCTAssertTrue(compactHtml.contains("leaf"))
        XCTAssertLessThan(elapsed, 10, "Deep outerHtml/ownText took \(elapsed) s")
    }

    func testOrderedSetContainsSubsetRemoveAndInsertAreLinear() {
        let count = 10_000
        let set = OrderedSet<Int>(sequence: 0..<count)
        let array = Array(0..<count)
        let other = Array(count..<(count * 2))

        let start = DispatchTime.now().uptimeNanoseconds
        XCTAssertFalse(set.intersects(other))
        XCTAssertTrue(set.intersects([count - 1]))
        XCTAssertTrue(set.isSubset(of: array))
        XCTAssertFalse(set.isSubset(of: Array(0..<(count - 1))))

        set.remove(0..<(count / 2))
        XCTAssertEqual(set.count, count / 2)
        XCTAssertEqual(set.first, count / 2)
        XCTAssertEqual(set.index(of: count - 1), count / 2 - 1)

        set.insert(0..<(count / 2), at: 0)
        XCTAssertEqual(set.count, count)
        XCTAssertEqual(set[0], 0)
        XCTAssertEqual(set[count - 1], count - 1)
        XCTAssertEqual(set.index(of: count - 1), count - 1)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertLessThan(elapsed, 5, "OrderedSet operations took \(elapsed) s")
    }

    func testCleanerAndWhitelistOnDeepAndStyledDocumentsAreLinear() throws {
        let depth = 450
        let whitelist = try Whitelist.relaxed()
            .addAttributes("div", "style")
            .addAttributes("a", "href")
            .addProtocols("a", "href", "#", "http", "https")
            .addCSSProperties("div", "color", "background-color", "margin")
        let html = String(repeating: "<div style=\"color:red\">", count: depth)
            + "<a href=\"#" + String(repeating: "a", count: 20_000) + "\">ok</a>"
            + String(repeating: "</div>", count: depth)
        let doc = try SwiftSoup.parse(html)

        let start = DispatchTime.now().uptimeNanoseconds
        let cleaned = try Cleaner(whitelist).clean(doc)
        let valid = try Cleaner(whitelist).isValid(doc)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertTrue(valid)
        XCTAssertEqual(try cleaned.select("div").size(), depth)
        XCTAssertEqual(try cleaned.select("a").text(), "ok")
        XCTAssertLessThan(elapsed, 10, "Cleaner/Whitelist took \(elapsed) s")
    }

    func testDocumentNormaliseManyTextNodesAndDuplicateBodiesIsLinear() throws {
        let count = 3_000
        let doc = Document("")
        let html = try doc.appendElement("html")
        _ = try html.appendElement("head")
        let body = try html.appendElement("body")
        try body.appendElement("p").text("end")
        var textNodes: [Node] = []
        textNodes.reserveCapacity(count)
        for i in 0..<count {
            textNodes.append(TextNode("t\(i)", ""))
        }
        try html.addChildren(textNodes)

        let start = DispatchTime.now().uptimeNanoseconds
        _ = try doc.normalise()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        let text = try doc.body()?.text() ?? ""
        XCTAssertTrue(text.hasPrefix("t0 t1"))
        XCTAssertTrue(text.hasSuffix("end"))
        XCTAssertLessThan(elapsed, 10, "Document.normalise took \(elapsed) s")
    }

    func testWrapRemainderDeepHtmlAndCachedDocumentBodyAndMaxPaddingAreLinear() throws {
        // 1. Node.wrap with many remainder siblings
        let doc = try SwiftSoup.parse("<div><span>target</span></div>")
        let target = try XCTUnwrap(doc.select("span").first())
        let wrapHtml = "<section></section>" + String(repeating: "<div></div>", count: 3_000)

        // 2. Document.body() repeated lookup with large <head>
        let headHeavy = try SwiftSoup.parse(
            "<html><head>" + String(repeating: "<meta name='a'>", count: 4_000) + "</head><body><p>ok</p></body></html>"
        )

        // 3. Deep pretty-print indentation is capped by maxPaddingWidth (30 by default)
        let depth = 1_500
        let deepDoc = Document("")
        let tag = try Tag.valueOf("div")
        let deepLeaf = Element(tag, "")
        try deepLeaf.appendText("x")
        var current = deepLeaf
        for _ in 1..<depth {
            let parent = Element(tag, "")
            try parent.appendChild(current)
            current = parent
        }
        try deepDoc.appendChild(current)

        // 4. Batch addChildren of non-leaf nodes into deep container + Element.html()
        var nonLeaves: [Node] = []
        nonLeaves.reserveCapacity(1_000)
        for i in 0..<1_000 {
            let p = Element(try Tag.valueOf("p"), "")
            try p.appendText("\(i)")
            nonLeaves.append(p)
        }

        let t0 = DispatchTime.now().uptimeNanoseconds
        try target.wrap(wrapHtml)
        let t1 = DispatchTime.now().uptimeNanoseconds
        var foundBodyCount = 0
        var foundHeadCount = 0
        for _ in 0..<1_000 {
            if headHeavy.body() != nil { foundBodyCount += 1 }
            if headHeavy.head() != nil { foundHeadCount += 1 }
        }
        let t2 = DispatchTime.now().uptimeNanoseconds
        try deepLeaf.addChildren(nonLeaves)
        let t3 = DispatchTime.now().uptimeNanoseconds
        let innerHtml = try deepLeaf.html()
        let t4 = DispatchTime.now().uptimeNanoseconds
        let prettyDeep = try deepDoc.outerHtml()
        let t5 = DispatchTime.now().uptimeNanoseconds
        let elapsed = Double(t5 - t0) / 1_000_000_000
        let breakdown = String(
            format: "wrap=%.3fs body=%.3fs addChildren=%.3fs html=%.3fs outerHtml=%.3fs",
            Double(t1 - t0) / 1e9,
            Double(t2 - t1) / 1e9,
            Double(t3 - t2) / 1e9,
            Double(t4 - t3) / 1e9,
            Double(t5 - t4) / 1e9
        )

        XCTAssertEqual(foundBodyCount, 1_000)
        XCTAssertEqual(foundHeadCount, 1_000)
        XCTAssertEqual(try doc.select("section > div").size(), 3_000)
        XCTAssertTrue(innerHtml.hasPrefix("x"))
        // With maxPaddingWidth = 30, 1,500-deep pretty HTML stays O(D) (~100 KB), not O(D^2) (~2.2 MB).
        XCTAssertLessThan(prettyDeep.utf8.count, 400_000)
        XCTAssertLessThan(elapsed, 10, "Round-2 DOM/serialization checks took \(elapsed) s (\(breakdown))")
    }

    func testBodyHeadCacheInvalidatesOnTagRenameXmlBeforeAfterAndNestedUnwrap() throws {
        // 1. Document.head()/body() cache must invalidate when tags are renamed.
        let doc = try SwiftSoup.parse("<html><head></head><body><p>hi</p></body></html>")
        let body = try XCTUnwrap(doc.body())
        let head = try XCTUnwrap(doc.head())
        try body.tagName("div")
        XCTAssertNil(doc.body())
        try body.tagName("body")
        XCTAssertTrue(doc.body() === body)
        try head.tagName("section")
        XCTAssertNil(doc.head())

        // 2. Elements.before/after on XML documents must preserve case & XML syntax for all siblings.
        let xmlDoc = try SwiftSoup.parse("<Root><Item>1</Item><Item>2</Item><Item>3</Item></Root>", "", Parser.xmlParser())
        xmlDoc.outputSettings().prettyPrint(pretty: false)
        try xmlDoc.select("Item").before("<MyTag/>")
        XCTAssertEqual(try xmlDoc.select("MyTag").array().map { $0.tagName() }, ["MyTag", "MyTag", "MyTag"])

        // 3. Elements.unwrap must unwrap descendants promoted by earlier groups and throw on duplicates.
        let nested = try SwiftSoup.parse("<div><a><b><c>text</c></b></a></div>")
        let targets = try nested.select("a, b, c")
        try targets.unwrap()
        XCTAssertEqual(try XCTUnwrap(nested.select("div").first()).html(), "text")

        let dupDoc = try SwiftSoup.parse("<div><span>1</span><span>2</span></div>")
        let firstSpan = try XCTUnwrap(dupDoc.select("span").first())
        XCTAssertThrowsError(try Elements([firstSpan, firstSpan]).unwrap())
    }
}
