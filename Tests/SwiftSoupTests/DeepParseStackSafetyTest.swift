import Foundation
import XCTest
@testable import SwiftSoup

final class DeepParseStackSafetyTest: XCTestCase {
    private final class FailureMessage: @unchecked Sendable {
        private let lock = NSLock()
        private var value: String?

        func set(_ value: String) {
            lock.lock()
            self.value = value
            lock.unlock()
        }

        func get() -> String? {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    private func runOnSmallStack(_ body: @escaping @Sendable () -> Void) -> Bool {
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            defer { done.signal() }
            body()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        return done.wait(timeout: .now() + 30) == .success
    }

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
        let failure = FailureMessage()
        let returned = runOnSmallStack {
            do {
                let document = try SwiftSoup.parse(html)
                guard let sentinel = Self.elementWithID("after", in: document) else {
                    failure.set("parse omitted the <\(sentinelTag) id=after> sentinel")
                    return
                }
                guard sentinel.tagName() == sentinelTag else {
                    failure.set("sentinel had <\(sentinel.tagName())>, expected <\(sentinelTag)>")
                    return
                }
                guard let body = document.body(),
                      !expectedAncestorPattern.isEmpty,
                      expectedPatternRepeats >= 0,
                      expectedOuterAncestors.last == "body" else {
                    failure.set("expected ancestor path must end at the document body")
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
                        failure.set("ancestor at position \(index + 1) was \(current?.nodeName() ?? "nil"), expected <\(expectedTag)>")
                        return
                    }
                    guard ancestor.nodeName() == expectedTag else {
                        failure.set("ancestor at position \(index + 1) was <\(ancestor.nodeName())>, expected <\(expectedTag)>")
                        return
                    }
                    if expectedTag == "body" && index == expectedAncestorCount - 1 && ancestor !== body {
                        failure.set("ancestor path ended at a different body element")
                        return
                    }
                    current = ancestor.parent()
                }
                let previousTag = try sentinel.previousElementSibling()?.tagName()
                guard previousTag == expectedPreviousSiblingTag else {
                    failure.set("sentinel previous element was \(previousTag ?? "nil"), expected \(expectedPreviousSiblingTag ?? "nil")")
                    return
                }
            } catch {
                failure.set("HTML parse or shape inspection threw: \(error)")
            }
        }
        XCTAssertTrue(returned, "DOM shape check did not return on a 512 KiB stack", file: file, line: line)
        XCTAssertNil(failure.get(), failure.get() ?? "end-tag recovery shape was incorrect", file: file, line: line)
    }

    func testDeepHTMLNestingAndClosingTagPlacementOnSmallStack() {
        let depth = 10_000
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
            String(repeating: "<span>", count: 10_000) + "</span><i id=after></i>",
            sentinelTag: "i", expectedAncestorPattern: ["span"], expectedPatternRepeats: 9_999,
            expectedOuterAncestors: ["body"],
            expectedPreviousSiblingTag: "span"
        )
        assertEndTagShape(
            String(repeating: "<div>", count: 10_000) + "</p><i id=after></i>",
            sentinelTag: "i", expectedAncestorPattern: ["div"], expectedPatternRepeats: 10_000,
            expectedOuterAncestors: ["body"],
            expectedPreviousSiblingTag: "p"
        )
        assertEndTagShape(
            String(repeating: "<ul><li>", count: 6_000) + "</li><i id=after></i>",
            sentinelTag: "i", expectedAncestorPattern: ["ul", "li"], expectedPatternRepeats: 5_999,
            expectedOuterAncestors: ["ul", "body"],
            expectedPreviousSiblingTag: "li"
        )
        assertEndTagShape(
            "<svg>" + String(repeating: "<g>", count: 10_000) + "</g><circle id=after></circle>",
            sentinelTag: "circle", expectedAncestorPattern: ["g"], expectedPatternRepeats: 9_999,
            expectedOuterAncestors: ["svg", "body"],
            expectedPreviousSiblingTag: "g"
        )
        assertEndTagShape(
            "<math>" + String(repeating: "<mrow>", count: 10_000) + "</mrow><mi id=after></mi>",
            sentinelTag: "mi", expectedAncestorPattern: ["mrow"], expectedPatternRepeats: 9_999,
            expectedOuterAncestors: ["math", "body"],
            expectedPreviousSiblingTag: "mrow"
        )
        assertEndTagShape(
            String(repeating: "<o:p>", count: 10_000) + "</o:p><i id=after></i>",
            sentinelTag: "i", expectedAncestorPattern: ["o:p"], expectedPatternRepeats: 9_999,
            expectedOuterAncestors: ["body"],
            expectedPreviousSiblingTag: "o:p"
        )
    }

    func testDeepXMLNestingParsesAndPreservesElementsOnSmallStack() {
        let depth = 12_000
        let splitDepth = depth / 2
        let partialClosures = depth - splitDepth
        let xml = "<root>" + String(repeating: "<x>", count: depth)
            + "<deep id='deep'/>"
            + String(repeating: "</x>", count: partialClosures)
            + "<partial id='partial'/>"
            + String(repeating: "</x>", count: depth - partialClosures)
            + "<full id='full'/></root>"
        let failure = FailureMessage()

        let returned = runOnSmallStack {
            do {
                if let problem = try Self.deepXMLShapeFailure(xml, depth: depth) {
                    failure.set(problem)
                }
            } catch {
                failure.set("XML parse or tree inspection threw: \(error)")
            }
        }

        XCTAssertTrue(returned, "deep XML parse or traversal did not return on a 512 KiB stack")
        XCTAssertNil(failure.get(), failure.get() ?? "deep XML nesting was not preserved exactly")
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
        XCTAssertNil(withoutBody.body())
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
        let depth = 560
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

}
