import Foundation
import XCTest
@testable import SwiftSoup

final class ParserDepthLimitTest: XCTestCase {
    private let limit = TreeBuilder.maximumOpenElementCount

    private func nested(_ name: String, count: Int) -> String {
        String(repeating: "<\(name)>", count: count)
            + String(repeating: "</\(name)>", count: count)
    }

    private func assertDepthLimitError(_ error: Error, file: StaticString = #filePath, line: UInt = #line) {
        guard case let Exception.Error(type, message) = error else {
            XCTFail("expected a parser depth-limit Exception, got \(error)", file: file, line: line)
            return
        }
        guard case .IllegalArgumentException = type else {
            XCTFail("expected IllegalArgumentException, got \(type)", file: file, line: line)
            return
        }
        XCTAssertTrue(message.contains("512"), message, file: file, line: line)
    }

    func testHTMLDocumentAndFragmentAccept512AndReject513OpenElements() throws {
        let parser = Parser.htmlParser()
        // The implied html and body elements use two stack slots; the implied
        // head is closed before the first content element is opened.
        let documentDepth = limit - 2
        let atLimit = try parser.parseInput(nested("x", count: documentDepth), "")
        XCTAssertEqual(try atLimit.select("x").size(), documentDepth)
        XCTAssertThrowsError(try parser.parseInput(nested("x", count: documentDepth + 1), "")) {
            self.assertDepthLimitError($0)
        }

        // A failed parse resets the reusable parser and does not retain deferred
        // attribute elements from the rejected parse.
        let noRangeParser = Parser.htmlParser().settings(ParseSettings(false, false, false))
        let rejectedWithAttrs = String(repeating: "<x a=1>", count: documentDepth + 1)
        XCTAssertThrowsError(try noRangeParser.parseInput(rejectedWithAttrs, "")) {
            self.assertDepthLimitError($0)
        }
        XCTAssertTrue(noRangeParser.getTreeBuilder().pendingAttributeElements.isEmpty)
        XCTAssertEqual(try parser.parseInput("<p>reused</p>", "").select("p").text(), "reused")

        // Context-free HTML fragment parsing also creates implied html/body nodes.
        let fragmentDepth = limit - 2
        let fragment = try Parser.parseFragment(nested("x", count: fragmentDepth), nil, [])
        XCTAssertEqual(fragment.count, 1)
        XCTAssertThrowsError(try Parser.parseFragment(nested("x", count: fragmentDepth + 1), nil, [])) {
            self.assertDepthLimitError($0)
        }

        let context = try Element(Tag.valueOf("div"), "")
        XCTAssertEqual(try Parser.parseFragment(nested("x", count: limit - 1), context, []).count, 1)
        XCTAssertThrowsError(try Parser.parseFragment(nested("x", count: limit), context, [])) {
            self.assertDepthLimitError($0)
        }
    }

    func testXMLDocumentAndFragmentAccept512AndReject513OpenElements() throws {
        let parser = Parser.xmlParser()
        let atLimit = try parser.parseInput(nested("x", count: limit), "")
        XCTAssertEqual(try atLimit.getElementsByTag("x").size(), limit)
        XCTAssertThrowsError(try parser.parseInput(nested("x", count: limit + 1), "")) {
            self.assertDepthLimitError($0)
        }
        XCTAssertEqual(try parser.parseInput("<root><sentinel/></root>", "").getElementsByTag("sentinel").size(), 1)

        XCTAssertEqual(try Parser.parseXmlFragment(nested("x", count: limit), "").count, 1)
        XCTAssertThrowsError(try Parser.parseXmlFragment(nested("x", count: limit + 1), "")) {
            self.assertDepthLimitError($0)
        }
    }

    func testHTMLReplacementFailurePreservesChildrenAndFormAssociations() throws {
        let document = try SwiftSoup.parse(
            "<form id='form'><input id='existing'><div id='host'><p id='old'>keep</p></div></form>"
        )
        let form = try XCTUnwrap(document.getElementById("form") as? FormElement)
        let host = try XCTUnwrap(document.getElementById("host"))
        let oldChild = try XCTUnwrap(host.childNode(0) as? Element)
        let priorControls = form.elements().array()
        let rejectedFragment = "<input id='rejected'>" + nested("x", count: limit)

        XCTAssertThrowsError(try host.html(rejectedFragment)) {
            self.assertDepthLimitError($0)
        }
        XCTAssertEqual(host.childNodes.count, 1)
        XCTAssertTrue(host.childNode(0) === oldChild)
        XCTAssertEqual(try host.text(), "keep")
        XCTAssertEqual(form.elements().array().count, priorControls.count)
        XCTAssertTrue(zip(form.elements().array(), priorControls).allSatisfy { $0.0 === $0.1 })

        try host.html("<input id='accepted'><b>ok</b>")
        let accepted = try XCTUnwrap(document.getElementById("accepted"))
        XCTAssertTrue(form.elements().array().contains { $0 === accepted })
        XCTAssertEqual(try host.text(), "ok")
    }

    func testXMLReplacementUsesXMLParserAndSucceedsWithinLimit() throws {
        let document = try SwiftSoup.parse("<root><host><old/></host></root>", "", Parser.xmlParser())
        let host = try XCTUnwrap(document.getElementsByTag("host").first())
        try host.html("<Item><Child/></Item>")
        XCTAssertEqual(host.child(0).tagName(), "Item")
        XCTAssertEqual(host.child(0).child(0).tagName(), "Child")

        try host.html("<old/>")
        let originalChild = try XCTUnwrap(host.childNodes.first)
        XCTAssertThrowsError(try host.html(nested("x", count: limit + 1))) {
            self.assertDepthLimitError($0)
        }
        XCTAssertEqual(host.childNodes.count, 1)
        XCTAssertTrue(host.childNodes[0] === originalChild)
    }

    func testLargeShallowInputAndMalformedTableRecoveryRemainSupported() throws {
        let manySiblings = String(repeating: "<i></i>", count: 2_000)
        XCTAssertEqual(try SwiftSoup.parse(manySiblings).getElementsByTag("i").size(), 2_000)
        XCTAssertEqual(try SwiftSoup.parse(Data(manySiblings.utf8), "").getElementsByTag("i").size(), 2_000)
        let recovered = try SwiftSoup.parse("<table><td>one<td>two</table>")
        XCTAssertEqual(try recovered.select("table > tbody > tr > td").size(), 2)

        let tooDeep = nested("x", count: limit)
        XCTAssertThrowsError(try SwiftSoup.clean(tooDeep, Whitelist.basic())) {
            self.assertDepthLimitError($0)
        }
        XCTAssertThrowsError(try SwiftSoup.isValid(tooDeep, Whitelist.basic())) {
            self.assertDepthLimitError($0)
        }
    }

    func testFormattingMarkersHaveTheSame512EntryBound() throws {
        let builder = HtmlTreeBuilder()
        for _ in 0..<limit {
            try builder.insertMarkerToFormattingElements()
        }
        XCTAssertThrowsError(try builder.insertMarkerToFormattingElements()) {
            self.assertDepthLimitError($0)
        }
    }

    func testFormattingDuplicatesCanReplaceAtMixedEntryLimit() throws {
        let builder = HtmlTreeBuilder()
        builder.initialiseParse([], [], ParseErrorList.noTracking(), builder.defaultSettings())
        try builder.processStartTag("body")
        for _ in 0..<(limit - 3) {
            try builder.insertMarkerToFormattingElements()
        }

        var original: [Element] = []
        for _ in 0..<3 {
            try builder.processStartTag("b")
            original.append(try XCTUnwrap(builder.currentElement()))
        }
        // The fourth equivalent entry evicts the earliest of the three.
        try builder.processStartTag("b")
        XCTAssertFalse(builder.isInActiveFormattingElements(original[0]))
        XCTAssertTrue(builder.isInActiveFormattingElements(original[1]))
        XCTAssertTrue(builder.isInActiveFormattingElements(original[2]))
        XCTAssertTrue(builder.isInActiveFormattingElements(try XCTUnwrap(builder.currentElement())))

        XCTAssertLessThan(builder.stack.count, limit)
        XCTAssertThrowsError(try builder.processStartTag("i")) { error in
            self.assertDepthLimitError(error)
            if case let Exception.Error(_, message) = error {
                XCTAssertTrue(message.contains("active formatting"), message)
            }
        }
    }

    func testFosterInsertionDepthFailureRestoresParserState() throws {
        let parser = Parser.htmlParser()
        let builder = try XCTUnwrap(parser.getTreeBuilder() as? HtmlTreeBuilder)
        let overLimit = String(repeating: "<div>", count: limit - 3) + "<table><span>"
        XCTAssertThrowsError(try parser.parseInput(overLimit, "")) {
            self.assertDepthLimitError($0)
        }
        XCTAssertFalse(builder.isFosterInserts())
        XCTAssertEqual(builder.currentElement()?.tagName(), "table")

        let recovered = try parser.parseInput("<p>reused</p>", "")
        XCTAssertEqual(try recovered.select("p").text(), "reused")
        XCTAssertFalse(builder.isFosterInserts())
    }

    func testFragmentLocalFormsKeepImmediateAssociations() throws {
        let fragment = try Parser.parseFragment("<form><input></form>", nil, [])
        var pending = fragment
        var form: FormElement?
        while let node = pending.popLast() {
            if let candidate = node as? FormElement {
                form = candidate
                break
            }
            pending.append(contentsOf: node.getChildNodes())
        }
        let unwrappedForm = try XCTUnwrap(form)
        XCTAssertEqual(unwrappedForm.elements().size(), 1)
    }

    func testDirectOpenStackPushEnforcesThe512ElementBound() throws {
        let builder = HtmlTreeBuilder()
        let element = try Element(Tag.valueOf("x"), "")
        builder.stack = Array(repeating: element, count: limit)

        XCTAssertThrowsError(try builder.push(element)) {
            self.assertDepthLimitError($0)
        }
        XCTAssertEqual(builder.stack.count, limit)
    }
}
