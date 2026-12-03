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

    func testDeepXMLNestingParsesAndPreservesAllElementsOnSmallStack() {
        let depth = 12_000
        let xml = String(repeating: "<x>", count: depth)
            + String(repeating: "</x>", count: depth)
        let result = ResultFlag()

        let returned = runOnSmallStack {
            guard let document = try? SwiftSoup.parse(xml, "", Parser.xmlParser()),
                  var node = document.getChildNodes().first as? Element else { return }
            var nested = 0
            while let child = node.getChildNodes().first as? Element {
                nested += 1
                node = child
            }
            result.set(nested == depth - 1)
        }

        XCTAssertTrue(returned, "deep XML parse or traversal did not return on a 512 KiB stack")
        XCTAssertTrue(result.get(), "deep XML nesting was not preserved exactly")
    }
}
