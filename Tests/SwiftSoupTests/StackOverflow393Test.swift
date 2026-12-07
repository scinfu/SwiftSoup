import XCTest
import Foundation
@testable import SwiftSoup

final class StackOverflow393Test: XCTestCase {

    private func makeDeepHTML(depth: Int) -> String {
        var s = "<html><body>"
        for _ in 0..<depth { s += "<div>" }
        s += "x"
        for _ in 0..<depth { s += "</div>" }
        s += "</body></html>"
        return s
    }

    private static func makeProgrammaticDeepDocument(depth: Int) throws -> Document {
        let document = Document.createShell("")
        let body = try XCTUnwrap(document.body())
        let tag = try Tag.valueOf("div")
        let text = TextNode(Array("x".utf8), [])
        var current: Node = text
        for _ in 0..<depth {
            let parent = Element(tag, "", skipChildReserve: true)
            parent.childNodes = [current]
            current.parentNode = parent
            current = parent
        }
        try body.appendChild(current)
        return document
    }

    private static func exerciseDeepDocument(depth: Int, emptyBody: Bool) throws -> String {
        weak var rootWitness: Node?
        do {
            let document = try makeProgrammaticDeepDocument(depth: depth)
            guard let body = document.body() else { return "missing body" }
            do {
                guard let root = body.childNodes.first else { return "missing subtree" }
                var count = 0
                var current: Node? = root
                while let node = current {
                    count += 1
                    current = node.childNodes.first
                }
                guard count == depth + 1 else {
                    return "expected \(depth + 1) nodes before operation; found \(count)"
                }
                rootWitness = root
            }
            if emptyBody {
                body.empty()
                guard body.childNodes.isEmpty else { return "children remain after empty" }
                guard rootWitness == nil else { return "empty retained the deep subtree" }
            }
            withExtendedLifetime(document) {}
        }
        guard rootWitness == nil else { return "document teardown retained the deep subtree" }
        return emptyBody ? "emptied and released" : "released"
    }

    /// Runs `body` on a Thread with an explicitly small stack and waits for it.
    /// Returns true if the thread finished cleanly. Before the iterative
    /// teardown fix a stack overflow crashed the whole process (EXC_BAD_ACCESS).
    private func runOnSmallStack(stackSize: Int, _ body: @escaping @Sendable () -> Void) -> Bool {
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            body()
            done.signal()
        }
        thread.stackSize = stackSize // bytes, multiple of 4 KiB
        thread.start()
        return done.wait(timeout: .now() + 30) == .success
    }

    // CONTROL A: shallow tree on a small stack — must survive.
    func testShallowOnSmallStackSurvives() {
        let html = makeDeepHTML(depth: 50)
        let ok = runOnSmallStack(stackSize: 512 * 1024) {
            var doc: Document? = try? SwiftSoup.parse(html)
            doc = nil
            _ = doc
        }
        XCTAssertTrue(ok, "shallow teardown should never overflow")
    }

    // CONTROL B: deep tree on the main thread's big stack — must survive.
    func testDeepOnMainThreadSurvives() throws {
        var doc: Document? = try Self.makeProgrammaticDeepDocument(depth: 12_000)
        doc = nil
        _ = doc
    }

    // REGRESSION (#393): deep tree released on a small-stack thread.
    // Before the fix this overflowed the recursive Node.deinit chain.
    func testDeepTeardownOnSmallStackSurvives() {
        let result = LockedTestValue<String>()
        let ok = runOnSmallStack(stackSize: 512 * 1024) {
            do {
                result.store(try Self.exerciseDeepDocument(depth: 12_000, emptyBody: false))
            } catch {
                result.store("deep document operation failed: \(error)")
            }
        }
        XCTAssertTrue(ok, "deep teardown overflowed the small-stack thread")
        XCTAssertEqual(result.load(), "released")
    }

    // REGRESSION (#393): same shape via Element.empty() on a uniquely-held deep subtree.
    func testDeepEmptyOnSmallStackSurvives() {
        let result = LockedTestValue<String>()
        let ok = runOnSmallStack(stackSize: 512 * 1024) {
            do {
                result.store(try Self.exerciseDeepDocument(depth: 12_000, emptyBody: true))
            } catch {
                result.store("deep document operation failed: \(error)")
            }
        }
        XCTAssertTrue(ok, "deep Element.empty() overflowed the small-stack thread")
        XCTAssertEqual(result.load(), "emptied and released")
    }
}
