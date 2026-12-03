import Foundation
import XCTest
@testable import SwiftSoup

final class DeepParseStackSafetyTest: XCTestCase {
    private final class ResultFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false

        func set(_ value: Bool) {
            lock.lock()
            self.value = value
            lock.unlock()
        }

        func get() -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return value
        }
    }

    private func runOnSmallStack(_ body: @escaping @Sendable () -> Void) -> Bool {
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            body()
            done.signal()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        return done.wait(timeout: .now() + 30) == .success
    }

    private func assertParsesOnSmallStack(_ html: String, file: StaticString = #filePath, line: UInt = #line) {
        let parsed = ResultFlag()
        let returned = runOnSmallStack {
            parsed.set((try? SwiftSoup.parse(html)) != nil)
        }
        XCTAssertTrue(returned, "HTML parsing did not return on a 512 KiB stack", file: file, line: line)
        XCTAssertTrue(parsed.get(), "HTML parsing failed", file: file, line: line)
    }

    func testDeepHTMLNestingParsesAndPreservesAllElementsOnSmallStack() throws {
        let depth = 10_000
        let html = String(repeating: "<x>", count: depth) + "</x>"
        let result = ResultFlag()

        let returned = runOnSmallStack {
            guard let document = try? SwiftSoup.parse(html),
                  let body = document.body(),
                  let elements = try? body.getElementsByTag("x") else { return }
            guard elements.size() == depth else { return }

            var node: Node = body
            var nested = 0
            while let element = node.getChildNodes().first as? Element,
                  element.tagName() == "x" {
                nested += 1
                node = element
            }
            result.set(nested == depth)
        }

        XCTAssertTrue(returned, "deep HTML parse or lookup did not return on a 512 KiB stack")
        XCTAssertTrue(result.get(), "deep HTML nesting was not preserved exactly")
    }

    func testDeepEndTagShapesParseOnSmallStack() {
        assertParsesOnSmallStack(String(repeating: "<span>", count: 10_000) + "</span>")
        assertParsesOnSmallStack(String(repeating: "<div>", count: 10_000) + "</p>")
        assertParsesOnSmallStack(String(repeating: "<ul><li>", count: 6_000) + "</li>")
        assertParsesOnSmallStack("<svg>" + String(repeating: "<g>", count: 10_000) + "</g>")
        assertParsesOnSmallStack("<math>" + String(repeating: "<mrow>", count: 10_000) + "</mrow>")
        assertParsesOnSmallStack(String(repeating: "<o:p>", count: 10_000) + "</o:p>")
    }

    func testDeepXMLNestingParsesPreservesElementsAndBodyLookupOnSmallStack() {
        // Keep the current upstream's recursive body() walk below its stack
        // failure threshold while still requiring it to search a deep XML tree.
        let depth = 1_000
        let xml = String(repeating: "<x>", count: depth)
            + String(repeating: "</x>", count: depth)
        let result = ResultFlag()

        let returned = runOnSmallStack {
            guard let document = try? SwiftSoup.parse(xml, "", Parser.xmlParser()),
                  var node = document.getChildNodes().first as? Element else { return }
            // XML does not synthesize an HTML body. This lookup must search
            // the complete deep tree before returning nil; checking only the
            // child chain below would leave Document.body() untested.
            guard document.body() == nil else { return }
            var nested = 0
            while let child = node.getChildNodes().first as? Element {
                nested += 1
                node = child
            }
            result.set(nested == depth - 1)
        }

        XCTAssertTrue(returned, "deep XML parse or traversal did not return on a 512 KiB stack")
        XCTAssertTrue(result.get(), "deep XML nesting or body lookup was incorrect")
    }

    func testOwnerDocumentLookupPreservesAncestorOverrideDispatch() throws {
        final class FixedOwnerElement: Element {
            let fixedOwner = Document("")
            override func ownerDocument() -> Document? { fixedOwner }
        }

        let document = Document("")
        let overridingAncestor = FixedOwnerElement(try Tag.valueOf("div"), "")
        let descendant = try Element(Tag.valueOf("span"), "")
        try document.appendChild(overridingAncestor)
        try overridingAncestor.appendChild(descendant)

        XCTAssertTrue(overridingAncestor.ownerDocument() === overridingAncestor.fixedOwner)
        XCTAssertTrue(descendant.ownerDocument() === overridingAncestor.fixedOwner)
    }
}
