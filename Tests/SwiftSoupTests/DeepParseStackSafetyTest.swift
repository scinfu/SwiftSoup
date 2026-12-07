import Foundation
import XCTest
@testable import SwiftSoup

final class DeepParseStackSafetyTest: XCTestCase {
    private static let repeatedHTMLDepth = 500
    private static let repeatedListCount = 240
    private static let xmlDepth = 500
    private static func elementWithID(_ id: String, in root: Node) -> Element? {
        var pending: [Node] = [root]
        while let node = pending.popLast() {
            if let element = node as? Element, element.id() == id { return element }
            pending.append(contentsOf: node.getChildNodes().reversed())
        }
        return nil
    }

    private static func deepXMLShapeFailure(_ xml: String, depth: Int) throws -> String? {
        let document = try SwiftSoup.parse(xml, "", Parser.xmlParser())
        let documentChildren = document.getChildNodes()
        guard documentChildren.count == 1,
              let root = documentChildren.first as? Element,
              root.tagName() == "root" else {
            return "XML document should contain only the root element"
        }

        let rootChildren = root.getChildNodes()
        guard rootChildren.count == 2,
              let firstWrapper = rootChildren.first as? Element,
              firstWrapper.tagName() == "x",
              let fullUnwind = rootChildren.dropFirst().first as? Element,
              fullUnwind.tagName() == "full",
              fullUnwind.id() == "full",
              fullUnwind.parent() === root,
              fullUnwind.getChildNodes().isEmpty else {
            return "full-unwind marker should follow the outermost wrapper under root"
        }

        let splitDepth = depth / 2
        var current = firstWrapper
        for level in 1...depth {
            guard current.tagName() == "x" else {
                return "level \(level) contained <\(current.tagName())>, expected <x>"
            }
            let children = current.getChildNodes()
            let expectedChildCount = level == splitDepth ? 2 : 1
            guard children.count == expectedChildCount,
                  let firstChild = children.first as? Element else {
                return "wrapper at level \(level) had \(children.count) children, expected \(expectedChildCount)"
            }

            if level == splitDepth {
                guard let marker = children.dropFirst().first as? Element,
                      marker.tagName() == "partial",
                      marker.id() == "partial",
                      marker.parent() === current,
                      marker.getChildNodes().isEmpty else {
                    return "partial-unwind marker should follow the remaining nested wrapper at level \(level)"
                }
            }
            if level == depth {
                guard firstChild.tagName() == "deep",
                      firstChild.id() == "deep",
                      firstChild.parent() === current,
                      firstChild.getChildNodes().isEmpty else {
                    return "deep marker should be the leaf under the deepest wrapper"
                }
            } else {
                guard firstChild.tagName() == "x" else {
                    return "wrapper at level \(level) did not continue with the nested x chain"
                }
                current = firstChild
            }
        }

        return nil
    }

    private func assertEndTagShape(
        _ html: String,
        sentinelTag: String,
        expectedAncestorPattern: [String],
        expectedPatternRepeats: Int,
        expectedOuterAncestors: [String] = [],
        expectedPreviousSiblingTag: String?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let failure = LockedTestValue<String>()
        let returned = runOnSmallStack {
            do {
                let document = try SwiftSoup.parse(html)
                guard let sentinel = Self.elementWithID("after", in: document) else {
                    failure.store("parse omitted the <\(sentinelTag) id=after> sentinel")
                    return
                }
                guard sentinel.tagName() == sentinelTag else {
                    failure.store("sentinel had <\(sentinel.tagName())>, expected <\(sentinelTag)>")
                    return
                }
                guard let body = document.body(),
                      !expectedAncestorPattern.isEmpty,
                      expectedPatternRepeats >= 0,
                      expectedOuterAncestors.last == "body" else {
                    failure.store("expected ancestor path must end at the document body")
                    return
                }
                let repeatedAncestorCount = expectedAncestorPattern.count * expectedPatternRepeats
                let expectedAncestorCount = repeatedAncestorCount + expectedOuterAncestors.count
                var current = sentinel.parent()
                for index in 0..<expectedAncestorCount {
                    let expectedTag = index < repeatedAncestorCount
                        ? expectedAncestorPattern[index % expectedAncestorPattern.count]
                        : expectedOuterAncestors[index - repeatedAncestorCount]
                    guard let ancestor = current else {
                        failure.store("ancestor at position \(index + 1) was \(current?.nodeName() ?? "nil"), expected <\(expectedTag)>")
                        return
                    }
                    guard ancestor.nodeName() == expectedTag else {
                        failure.store("ancestor at position \(index + 1) was <\(ancestor.nodeName())>, expected <\(expectedTag)>")
                        return
                    }
                    if expectedTag == "body" && index == expectedAncestorCount - 1 && ancestor !== body {
                        failure.store("ancestor path ended at a different body element")
                        return
                    }
                    current = ancestor.parent()
                }
                let previousTag = try sentinel.previousElementSibling()?.tagName()
                guard previousTag == expectedPreviousSiblingTag else {
                    failure.store("sentinel previous element was \(previousTag ?? "nil"), expected \(expectedPreviousSiblingTag ?? "nil")")
                    return
                }
            } catch {
                failure.store("HTML parse or shape inspection threw: \(error)")
            }
        }
        guard returned else {
            XCTFail("DOM shape check did not return on a 512 KiB stack", file: file, line: line)
            return
        }
        XCTAssertNil(failure.load(), failure.load() ?? "end-tag recovery shape was incorrect", file: file, line: line)
    }

    func testDeepHTMLNestingAndClosingTagPlacementOnSmallStack() {
        let depth = Self.repeatedHTMLDepth
        let html = String(repeating: "<x>", count: depth) + "</x><i id=after></i>"
        assertEndTagShape(
            html,
            sentinelTag: "i",
            expectedAncestorPattern: ["x"],
            expectedPatternRepeats: depth - 1,
            expectedOuterAncestors: ["body"],
            expectedPreviousSiblingTag: "x"
        )
    }

    func testDeepEndTagShapesParseOnSmallStack() {
        // SVG/MathML tree-construction namespaces are not implemented in this
        // builder yet; these shapes pin the currently handled tag stack paths.
        assertEndTagShape(
            String(repeating: "<span>", count: Self.repeatedHTMLDepth) + "</span><i id=after></i>",
            sentinelTag: "i", expectedAncestorPattern: ["span"], expectedPatternRepeats: Self.repeatedHTMLDepth - 1,
            expectedOuterAncestors: ["body"],
            expectedPreviousSiblingTag: "span"
        )
        assertEndTagShape(
            String(repeating: "<div>", count: Self.repeatedHTMLDepth) + "</p><i id=after></i>",
            sentinelTag: "i", expectedAncestorPattern: ["div"], expectedPatternRepeats: Self.repeatedHTMLDepth,
            expectedOuterAncestors: ["body"],
            expectedPreviousSiblingTag: "p"
        )
        assertEndTagShape(
            String(repeating: "<ul><li>", count: Self.repeatedListCount) + "</li><i id=after></i>",
            sentinelTag: "i", expectedAncestorPattern: ["ul", "li"], expectedPatternRepeats: Self.repeatedListCount - 1,
            expectedOuterAncestors: ["ul", "body"],
            expectedPreviousSiblingTag: "li"
        )
        assertEndTagShape(
            "<svg>" + String(repeating: "<g>", count: Self.repeatedHTMLDepth) + "</g><circle id=after></circle>",
            sentinelTag: "circle", expectedAncestorPattern: ["g"], expectedPatternRepeats: Self.repeatedHTMLDepth - 1,
            expectedOuterAncestors: ["svg", "body"],
            expectedPreviousSiblingTag: "g"
        )
        assertEndTagShape(
            "<math>" + String(repeating: "<mrow>", count: Self.repeatedHTMLDepth) + "</mrow><mi id=after></mi>",
            sentinelTag: "mi", expectedAncestorPattern: ["mrow"], expectedPatternRepeats: Self.repeatedHTMLDepth - 1,
            expectedOuterAncestors: ["math", "body"],
            expectedPreviousSiblingTag: "mrow"
        )
        assertEndTagShape(
            String(repeating: "<o:p>", count: Self.repeatedHTMLDepth) + "</o:p><i id=after></i>",
            sentinelTag: "i", expectedAncestorPattern: ["o:p"], expectedPatternRepeats: Self.repeatedHTMLDepth - 1,
            expectedOuterAncestors: ["body"],
            expectedPreviousSiblingTag: "o:p"
        )
    }

    func testDeepXMLNestingParsesAndPreservesElementsOnSmallStack() {
        let depth = Self.xmlDepth
        let splitDepth = depth / 2
        let partialClosures = depth - splitDepth
        let xml = "<root>" + String(repeating: "<x>", count: depth)
            + "<deep id='deep'/>"
            + String(repeating: "</x>", count: partialClosures)
            + "<partial id='partial'/>"
            + String(repeating: "</x>", count: depth - partialClosures)
            + "<full id='full'/></root>"
        let failure = LockedTestValue<String>()

        let returned = runOnSmallStack {
            do {
                if let problem = try Self.deepXMLShapeFailure(xml, depth: depth) {
                    failure.store(problem)
                }
            } catch {
                failure.store("XML parse or tree inspection threw: \(error)")
            }
        }

        guard returned else {
            XCTFail("deep XML parse or traversal did not return on a 512 KiB stack")
            return
        }
        XCTAssertNil(failure.load(), failure.load() ?? "deep XML nesting was not preserved exactly")
    }

    func testBodyLookupReturnsFirstDocumentOrderMatchAndNilWhenMissing() throws {
        let document = try SwiftSoup.parse(
            "<root><left><branch><branch><body id='first'/></branch></branch></left><right><body id='second'/></right></root>",
            "",
            Parser.xmlParser()
        )
        let expected = try XCTUnwrap(document.getElementById("first"))
        XCTAssertTrue(document.body() === expected)
        XCTAssertEqual(document.body()?.id(), "first")

        let withoutBody = try SwiftSoup.parse("<root><left/><right/></root>", "", Parser.xmlParser())
        let originalHTML = try withoutBody.outerHtml()
        XCTAssertNil(withoutBody.head())
        XCTAssertNil(withoutBody.body())
        XCTAssertEqual(try withoutBody.outerHtml(), originalHTML)
    }

    func testDeepHeadAndBodyLookupsAreStackSafe() throws {
        let depth = 12_000
        func documentWithDeepChild(_ childTag: String, id: String? = nil) throws -> Document {
            let document = Document("")
            let child = try Element(Tag.valueOf(childTag), "", skipChildReserve: true)
            if let id { try child.attr("id", id) }
            var current = child
            let wrapperTag = try Tag.valueOf("x")
            for _ in 0..<depth {
                let wrapper = Element(wrapperTag, "", skipChildReserve: true)
                wrapper.childNodes = [current]
                current.parentNode = wrapper
                current = wrapper
            }
            let root = try Element(Tag.valueOf("root"), "", skipChildReserve: true)
            root.childNodes = [current]
            current.parentNode = root
            document.childNodes = [root]
            root.parentNode = document
            return document
        }
        let headDocument = try documentWithDeepChild("head", id: "deep-head")
        let bodyDocument = try documentWithDeepChild("body", id: "deep-body")
        let missingDocument = try documentWithDeepChild("leaf")

        typealias LookupResults = (head: Element?, body: Element?, missingBody: Element?, missingHead: Element?)
        let results = LockedTestValue<LookupResults>()
        let documents = UncheckedSendable(value: (head: headDocument, body: bodyDocument, missing: missingDocument))
        let returned = runOnSmallStack {
            results.store((
                head: documents.value.head.head(),
                body: documents.value.body.body(),
                missingBody: documents.value.missing.body(),
                missingHead: documents.value.missing.head()
            ))
        }
        guard returned else {
            XCTFail("deep document finder did not return on a 512 KiB stack")
            return
        }
        guard let results = results.load() else {
            XCTFail("deep document finder produced no results")
            return
        }
        XCTAssertEqual(results.head?.id(), "deep-head")
        XCTAssertEqual(results.body?.id(), "deep-body")
        XCTAssertNil(results.missingBody)
        XCTAssertNil(results.missingHead)
    }

    func testFragmentParsingUsesDeepProgrammaticContextOnSmallStack() throws {
        let depth = 12_000
        let tag = try Tag.valueOf("div")
        let context = Element(tag, "", skipChildReserve: true)
        var root = context
        for _ in 0..<depth {
            let parent = Element(tag, "", skipChildReserve: true)
            parent.childNodes = [root]
            root.parentNode = parent
            root = parent
        }
        let rootBox = UncheckedSendable(value: root)
        let contextBox = UncheckedSendable(value: context)
        let result = LockedTestValue<Int>()
        let returned = runOnSmallStack {
            do {
                var ancestorCount = 0
                var ancestor: Element? = contextBox.value
                while let current = ancestor {
                    ancestorCount += 1
                    ancestor = current.parent()
                }
                guard ancestorCount == depth + 1 else {
                    result.store(-2)
                    return
                }
                let count = try withExtendedLifetime(rootBox.value) {
                    try Parser.parseFragment("<b>ok</b>", contextBox.value, []).count
                }
                result.store(count)
            } catch {
                result.store(-1)
            }
        }
        guard returned else {
            XCTFail("fragment parsing did not return for a deep programmatic context")
            return
        }
        XCTAssertEqual(result.load(), 1)
    }

    func testBodyLookupSkipsMatchingNonElementSubtreeAndUsesSiblingOrder() throws {
        let document = Document("")
        let maskingNode = BodyNamedDataNode("mask", "")
        let maskedBody = try Element(Tag.valueOf("body"), "")
        let laterBody = try Element(Tag.valueOf("body"), "")
        try laterBody.attr("id", "later")

        document.childNodes = [maskingNode, laterBody]
        maskingNode.parentNode = document
        laterBody.parentNode = document
        maskingNode.childNodes = [maskedBody]
        maskedBody.parentNode = maskingNode
        // Corrupt the preceding node's index: an index-based sibling walk would
        // skip the valid body at the next array position.
        maskingNode.setSiblingIndex(1)

        XCTAssertTrue(document.body() === laterBody)
    }

    func testBodyLookupIgnoresStaleSiblingIndexOnPrecedingLeaf() throws {
        let document = Document("")
        let precedingLeaf = try Element(Tag.valueOf("div"), "")
        let body = try Element(Tag.valueOf("body"), "")
        document.childNodes = [precedingLeaf, body]
        precedingLeaf.parentNode = document
        body.parentNode = document

        // The correct body remains the next child in array/document order.
        // An index-based walk using the leaf's stale index would jump over it.
        precedingLeaf.setSiblingIndex(1)

        XCTAssertTrue(document.body() === body)
    }

    func testBodyLookupKeepsChildSnapshotAcrossReentrantMutation() throws {
        let document = Document("")
        let mutatingNode = MutatingDataNode("mutation", "")
        let body = try Element(Tag.valueOf("body"), "")
        document.childNodes = [mutatingNode, body]
        mutatingNode.parentNode = document
        body.parentNode = document
        mutatingNode.onNameLookup = {
            document.childNodes = [mutatingNode]
            body.parentNode = nil
        }

        XCTAssertTrue(document.body() === body)
    }

    private final class BodyNamedDataNode: DataNode {
        init(_ data: String, _ baseUri: String) {
            super.init(Array(data.utf8), Array(baseUri.utf8))
        }

        override func nodeName() -> String { "body" }
        override func nodeNameUTF8() -> [UInt8] { Array("body".utf8) }
    }

    private final class MutatingDataNode: DataNode {
        var onNameLookup: (() -> Void)?

        init(_ data: String, _ baseUri: String) {
            super.init(Array(data.utf8), Array(baseUri.utf8))
        }

        override func nodeNameUTF8() -> [UInt8] {
            let callback = onNameLookup
            onNameLookup = nil
            callback?()
            return Array("#data".utf8)
        }
    }

    private func assertDeepContainerShape(_ firstWrapper: Element?, depth: Int, file: StaticString = #filePath, line: UInt = #line) throws {
        var wrapper = try XCTUnwrap(firstWrapper, "missing outer wrapper", file: file, line: line)
        for level in 1..<depth {
            XCTAssertEqual(wrapper.tagName(), "div", "wrapper at level \(level)", file: file, line: line)
            let children = wrapper.getChildNodes()
            XCTAssertEqual(children.count, 1, "wrapper at level \(level) should contain only the next wrapper", file: file, line: line)
            wrapper = try XCTUnwrap(children.first as? Element, "wrapper at level \(level) must contain an element", file: file, line: line)
        }

        XCTAssertEqual(wrapper.tagName(), "div", "deepest wrapper", file: file, line: line)
        let children = wrapper.getChildNodes()
        XCTAssertEqual(children.count, 2, "table and following paragraph should be siblings", file: file, line: line)
        let table = try XCTUnwrap(children.first as? Element, "deepest wrapper must start with a table", file: file, line: line)
        let paragraph = try XCTUnwrap(children.dropFirst().first as? Element, "deepest wrapper must have a following element", file: file, line: line)
        XCTAssertEqual(table.tagName(), "table", file: file, line: line)
        XCTAssertEqual(paragraph.tagName(), "p", file: file, line: line)
        XCTAssertTrue(table.parent() === wrapper, file: file, line: line)
        XCTAssertTrue(paragraph.parent() === wrapper, file: file, line: line)
        XCTAssertTrue(try paragraph.previousElementSibling() === table, file: file, line: line)
        XCTAssertEqual(paragraph.id(), "after-table", file: file, line: line)
        XCTAssertEqual(try paragraph.text(), "tail", file: file, line: line)

        let tableChildren = table.getChildNodes()
        XCTAssertEqual(tableChildren.count, 1, "table should receive an implied tbody", file: file, line: line)
        let tbody = try XCTUnwrap(tableChildren.first as? Element, "table child should be tbody", file: file, line: line)
        XCTAssertEqual(tbody.tagName(), "tbody", file: file, line: line)
        let bodyRows = tbody.getChildNodes()
        XCTAssertEqual(bodyRows.count, 1, "implied tbody should contain one row", file: file, line: line)
        let row = try XCTUnwrap(bodyRows.first as? Element, "tbody child should be tr", file: file, line: line)
        XCTAssertEqual(row.tagName(), "tr", file: file, line: line)
        let cells = row.getChildNodes()
        XCTAssertEqual(cells.count, 2, "the next td should close the first cell and produce a second", file: file, line: line)
        let firstCell = try XCTUnwrap(cells.first as? Element, "first row child should be a cell", file: file, line: line)
        let secondCell = try XCTUnwrap(cells.dropFirst().first as? Element, "second row child should be a cell", file: file, line: line)
        XCTAssertEqual(firstCell.tagName(), "td", file: file, line: line)
        XCTAssertEqual(secondCell.tagName(), "td", file: file, line: line)
        XCTAssertEqual(try firstCell.text(), "one", file: file, line: line)
        XCTAssertEqual(try secondCell.text(), "two", file: file, line: line)
    }

    func testDeepContainersPreserveImplicitTableStructureInDocumentsAndFragments() throws {
        let depth = 500
        let nestedContent = String(repeating: "<div>", count: depth)
            + "<table><td>one<td>two</table><p id='after-table'>tail</p>"
            + String(repeating: "</div>", count: depth)

        let document = try SwiftSoup.parse("<div id='host'>\(nestedContent)</div>")
        let host = try XCTUnwrap(document.getElementById("host"))
        let documentChildren = host.getChildNodes()
        XCTAssertEqual(documentChildren.count, 1, "document host should contain only the wrapper tree")
        try assertDeepContainerShape(try XCTUnwrap(documentChildren.first as? Element, "document host child must be a wrapper"), depth: depth)

        let context = try Element(Tag.valueOf("div"), "")
        let fragment = try Parser.parseFragment(nestedContent, context, [])
        XCTAssertEqual(fragment.count, 1, "fragment should retain one outer wrapper")
        try assertDeepContainerShape(try XCTUnwrap(fragment.first as? Element, "fragment root must be a wrapper"), depth: depth)
    }

    func testDeepWrapRemainsStackSafeWithinParserLimit() throws {
        let depth = Self.repeatedHTMLDepth
        let wrapperHTML = String(repeating: "<div>", count: depth) + String(repeating: "</div>", count: depth)
        let failure = LockedTestValue<String>()
        let returned = runOnSmallStack {
            do {
                let document = try SwiftSoup.parse("<p id='target'>ok</p>")
                guard let target = try document.getElementById("target") else {
                    failure.store("missing target element")
                    return
                }
                _ = try target.wrap(wrapperHTML)
                var divAncestors = 0
                var current = target.parent()
                while let parent = current, parent.tagName() == "div" {
                    divAncestors += 1
                    current = parent.parent()
                }
                if divAncestors != depth {
                    failure.store("expected \(depth) div ancestors after wrap, found \(divAncestors)")
                }
            } catch {
                failure.store("deep wrap threw: \(error)")
            }
        }
        guard returned else {
            XCTFail("deep wrap did not return on a 512 KiB stack")
            return
        }
        XCTAssertNil(failure.load(), failure.load() ?? "deep wrap produced unexpected tree shape")
    }

    func testDeepHasTextAndCssSelectorAreStackSafe() throws {
        let textDepth = 12_000
        let tag = try Tag.valueOf("div")
        let blankDoc = Document("")
        var blankRoot: Element = Element(tag, "", skipChildReserve: true)
        let whitespace = TextNode(Array("   \n\t ".utf8), [])
        blankRoot.childNodes = [whitespace]
        whitespace.parentNode = blankRoot
        for _ in 1..<textDepth {
            let parent = Element(tag, "", skipChildReserve: true)
            parent.childNodes = [blankRoot]
            blankRoot.parentNode = parent
            blankRoot = parent
        }
        blankDoc.childNodes = [blankRoot]
        blankRoot.parentNode = blankDoc

        let textDoc = Document("")
        let leaf = try Element(Tag.valueOf("span"), "", skipChildReserve: true)
        let text = TextNode(Array("ok".utf8), [])
        leaf.childNodes = [text]
        text.parentNode = leaf
        var textRoot: Element = leaf
        for _ in 0..<textDepth {
            let parent = Element(tag, "", skipChildReserve: true)
            parent.childNodes = [textRoot]
            textRoot.parentNode = parent
            textRoot = parent
        }
        textDoc.childNodes = [textRoot]
        textRoot.parentNode = textDoc

        let selectorDepth = 2_000
        let selectorDoc = Document("")
        let selectorLeaf = try Element(Tag.valueOf("span"), "", skipChildReserve: true)
        var selectorRoot: Element = selectorLeaf
        for _ in 0..<selectorDepth {
            let parent = Element(tag, "", skipChildReserve: true)
            parent.childNodes = [selectorRoot]
            selectorRoot.parentNode = parent
            selectorRoot = parent
        }
        let body = try Element(Tag.valueOf("body"), "", skipChildReserve: true)
        body.childNodes = [selectorRoot]
        selectorRoot.parentNode = body
        selectorDoc.childNodes = [body]
        body.parentNode = selectorDoc

        let boxes = UncheckedSendable(value: (
            blankDoc: blankDoc,
            textDoc: textDoc,
            selectorDoc: selectorDoc,
            selectorLeaf: selectorLeaf
        ))
        let failure = LockedTestValue<String>()
        let returned = runOnSmallStack {
            do {
                if boxes.value.blankDoc.hasText() {
                    failure.store("whitespace-only deep tree reported hasText() == true")
                    return
                }
                if !boxes.value.textDoc.hasText() {
                    failure.store("deep tree with leaf text reported hasText() == false")
                    return
                }
                let selector = try withExtendedLifetime(boxes.value.selectorDoc) {
                    try boxes.value.selectorLeaf.cssSelector()
                }
                let expected = "body" + String(repeating: " > div", count: selectorDepth) + " > span"
                if selector != expected {
                    failure.store("deep cssSelector() mismatch (length \(selector.count) vs \(expected.count))")
                }
            } catch {
                failure.store("deep hasText/cssSelector threw: \(error)")
            }
        }
        guard returned else {
            XCTFail("deep hasText()/cssSelector() did not return on a 512 KiB stack")
            return
        }
        XCTAssertNil(failure.load(), failure.load() ?? "deep hasText()/cssSelector() failed")
    }

}
