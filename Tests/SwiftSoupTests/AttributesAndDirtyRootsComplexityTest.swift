import Foundation
import XCTest
@testable import SwiftSoup

final class AttributesAndDirtyRootsComplexityTest: XCTestCase {
    func testPutManyAttributesMaintainsIndexInLinearTime() throws {
        let count = 5_000
        let attrs = Attributes()
        let start = DispatchTime.now().uptimeNanoseconds
        for i in 0..<count {
            try attrs.put("data-k\(i)", "v\(i)")
        }
        for i in 0..<count {
            XCTAssertEqual(attrs.get(key: "data-k\(i)"), "v\(i)")
            XCTAssertEqual(try attrs.getIgnoreCase(key: "DATA-K\(i)"), "v\(i)")
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000
        XCTAssertEqual(attrs.size(), count)
        XCTAssertLessThan(elapsed, 10, "Inserting and reading \(count) attributes took \(elapsed) s")
    }

    func testDuplicateBodyAndXmlDeclarationAttributesMergeLinearly() throws {
        let count = 3_000
        let bodyAttrs = (0..<count).map { "a\($0)=\($0)" }.joined(separator: " ")
        let html = "<html><body a0=keep><body \(bodyAttrs)>ok</body></html>"
        let xmlAttrs = (0..<count).map { "x\($0)=\"\($0)\"" }.joined(separator: " ")
        let xml = "<?xml version=\"1.0\" \(xmlAttrs)?><root/>"

        let start = DispatchTime.now().uptimeNanoseconds
        let doc = try SwiftSoup.parse(html)
        let xmlDoc = try SwiftSoup.parse(xml, "", Parser.xmlParser())
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        let body = try XCTUnwrap(doc.body())
        XCTAssertEqual(try body.attr("a0"), "keep")
        XCTAssertEqual(try body.attr("a\(count - 1)"), "\(count - 1)")
        XCTAssertEqual(body.getAttributes()?.size(), count)
        let decl = try XCTUnwrap(xmlDoc.childNodes.first as? XmlDeclaration)
        XCTAssertEqual(decl.getAttributes()?.size(), count + 1)
        XCTAssertLessThan(elapsed, 10, "Duplicate body / XML declaration took \(elapsed) s")
    }

    func testDeferredLargeAttributeBatchReadsAndEqualsStayLinearAndDeferred() throws {
        let count = 3_000
        let attrsMarkup = (0..<count).map { "data-k\($0)=v\($0)" }.joined(separator: " ")
        let doc = try SwiftSoup.parse("<div \(attrsMarkup)></div><div \(attrsMarkup)></div>")
        let divs = try doc.select("div").array()
        XCTAssertEqual(divs.count, 2)
        let first = try XCTUnwrap(divs[0].attributes)
        let second = try XCTUnwrap(divs[1].attributes)

        let start = DispatchTime.now().uptimeNanoseconds
        XCTAssertTrue(first.equals(o: second))
        for i in 0..<count {
            XCTAssertEqual(first.get(key: "data-k\(i)"), "v\(i)")
            XCTAssertTrue(first.hasKeyIgnoreCase(key: "DATA-K\(i)"))
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertTrue(first.attributes.isEmpty, "Canonical deferred reads and equals should not materialize")
        XCTAssertTrue(second.attributes.isEmpty)
        XCTAssertLessThan(elapsed, 10, "Large deferred batch lookups took \(elapsed) s")
    }

    func testRemoveAllCompactAndLowercaseAllKeysAreLinear() throws {
        let count = 4_000
        let attrs = Attributes()
        for i in 0..<count {
            try attrs.put("DATA-K\(i)", "v\(i)")
        }

        let start = DispatchTime.now().uptimeNanoseconds
        attrs.lowercaseAllKeys()
        XCTAssertEqual(attrs.get(key: "data-k0"), "v0")
        XCTAssertEqual(attrs.get(key: "data-k\(count - 1)"), "v\(count - 1)")

        attrs.compactAndMutate { attr in
            let key = attr.getKey()
            if key.hasSuffix("0") {
                return AttributeMutation(keep: true, newValue: Array("updated".utf8))
            }
            return AttributeMutation(keep: true)
        }
        XCTAssertEqual(attrs.get(key: "data-k0"), "updated")

        let keysToRemove = (0..<(count / 2)).map { Array("data-k\($0)".utf8) }
        attrs.removeAll(keys: keysToRemove)
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(attrs.size(), count / 2)
        XCTAssertFalse(attrs.hasKey(key: "data-k0"))
        XCTAssertEqual(attrs.get(key: "data-k\(count - 1)"), "v\(count - 1)")
        XCTAssertLessThan(elapsed, 10, "Bulk attribute operations took \(elapsed) s")
    }

    func testSharedAttributeAndAttributesAcrossManyOwnersAreLinear() throws {
        let count = 2_000
        let sharedAttr = try Attribute(key: "data-shared", value: "v0")
        let sharedCollection = Attributes()
        try sharedCollection.put("title", "t0")

        let start = DispatchTime.now().uptimeNanoseconds
        var attrContainers: [Attributes] = []
        attrContainers.reserveCapacity(count)
        for _ in 0..<count {
            let a = Attributes()
            a.put(attribute: sharedAttr)
            attrContainers.append(a)
        }
        sharedAttr.setValue(value: Array("v1".utf8))

        var nodes: [Element] = []
        nodes.reserveCapacity(count)
        let tag = try Tag.valueOf("p")
        for _ in 0..<count {
            nodes.append(Element(tag, "", sharedCollection))
        }
        try sharedCollection.put("title", "t1")
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(attrContainers.last?.get(key: "data-shared"), "v1")
        XCTAssertEqual(try nodes.last?.attr("title"), "t1")
        XCTAssertLessThan(elapsed, 10, "Shared attribute/collection ownership took \(elapsed) s")
    }

    func testRegisterDirtySourceRootManyMutationsAndLazyPruning() throws {
        let count = 5_000
        var html = "<!DOCTYPE html><html><head></head><body><div id='wrap'>"
        for i in 0..<count {
            html += "<span id='s\(i)'>a</span>"
        }
        html += "</div></body></html>"
        let doc = try SwiftSoup.parse(html)
        doc.outputSettings().prettyPrint(pretty: false)
        // Isolate post-parse dirty-root registration independently of parser bookkeeping.
        doc.dirtySourceRoots.removeAll()
        let spans = try doc.select("span").array()
        XCTAssertEqual(spans.count, count)
        XCTAssertTrue(doc.currentDirtySourceRoots().isEmpty)

        let start = DispatchTime.now().uptimeNanoseconds
        for (idx, span) in spans.enumerated() {
            try span.attr("data-i", "\(idx)")
        }
        let rootsBeforeWrap = doc.currentDirtySourceRoots()
        let patched = try doc.outerHtml()
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000_000

        XCTAssertEqual(rootsBeforeWrap.count, count)
        XCTAssertTrue(patched.contains("data-i=\"\(count - 1)\""))
        XCTAssertLessThan(elapsed, 10, "Mutating \(count) source-tracked spans took \(elapsed) s")

        // Now dirty an ancestor and verify currentDirtySourceRoots prunes all descendants.
        let wrap = try XCTUnwrap(doc.getElementById("wrap"))
        try wrap.attr("data-wrap", "1")
        let prunedRoots = doc.currentDirtySourceRoots()
        XCTAssertEqual(prunedRoots.count, 1)
        XCTAssertTrue(prunedRoots.first === wrap)
        let patches = try doc.sourcePatches()
        XCTAssertEqual(patches.count, 1)
    }

    func testSharedAttributesDeduplicatesOwnerAfterDeadSlotAndPrunesTransientOwners() throws {
        let shared = Attributes()
        try shared.put("data-x", "1")
        let primary = Element(try Tag.valueOf("div"), "")
        primary.attributes = shared

        var transient: Element? = Element(try Tag.valueOf("span"), "")
        transient!.attributes = shared
        let survivor = Element(try Tag.valueOf("p"), "")
        survivor.attributes = shared
        // Release transient so additionalOwnerNodes has [Weak(nil), Weak(survivor)].
        transient = nil
        // Re-adding survivor must not create a duplicate entry in the free slot.
        shared.addOwner(survivor)
        let liveCount = (shared.additionalOwnerNodes ?? []).filter { $0.value === survivor }.count
        XCTAssertEqual(liveCount, 1)

        // Repeatedly attaching transient unmutated owners must stay bounded via periodic compaction.
        for _ in 0..<2_000 {
            let temp = Element(try Tag.valueOf("em"), "")
            temp.attributes = shared
        }
        XCTAssertLessThan((shared.additionalOwnerNodes ?? []).count, 200)
    }
}
