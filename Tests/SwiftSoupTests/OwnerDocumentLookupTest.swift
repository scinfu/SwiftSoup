import XCTest
@testable import SwiftSoup

final class OwnerDocumentLookupTest: XCTestCase {
    func testLookupFollowsReparentingAndDetachment() throws {
        let first = try SwiftSoup.parse("<main><p>one</p></main>")
        let second = try SwiftSoup.parse("<section></section>")
        let paragraph = try XCTUnwrap(first.getElementsByTag("p").first())
        let text = paragraph.childNode(0)
        XCTAssertTrue(first.ownerDocument() === first)
        XCTAssertTrue(text.ownerDocument() === first)
        try XCTUnwrap(second.body()).appendChild(paragraph)
        XCTAssertTrue(paragraph.ownerDocument() === second)
        XCTAssertTrue(text.ownerDocument() === second)
        try paragraph.remove()
        XCTAssertNil(paragraph.ownerDocument())
        XCTAssertNil(text.ownerDocument())
    }

    func testAncestorOverrideIsNotBypassed() throws {
        let physical = Document("")
        let logical = Document("")
        let ancestor = RedirectElement(try Tag.valueOf("section"), "")
        ancestor.redirect = logical
        try physical.appendChild(ancestor)
        let paragraph = try ancestor.appendElement("p")
        try paragraph.text("value")
        XCTAssertTrue(paragraph.ownerDocument() === logical)
        XCTAssertTrue(paragraph.childNode(0).ownerDocument() === logical)
        XCTAssertTrue(paragraph.getOutputSettings() === logical.outputSettings())
        ancestor.redirect = nil
        XCTAssertNil(paragraph.ownerDocument())
        XCTAssertNil(paragraph.childNode(0).ownerDocument())
    }

    func testDocumentOverrideIsNotBypassedFromChild() throws {
        let logical = Document("")
        let physical = RedirectDocument("")
        physical.redirect = logical
        let child = try physical.appendElement("div")
        XCTAssertTrue(child.ownerDocument() === logical)
        XCTAssertTrue(child.getOutputSettings() === logical.outputSettings())
    }

    func testNodeOverrideIsNotBypassedFromDescendant() throws {
        let logical = Document("")
        let physical = Document("")
        let redirect = RedirectNode(logical)
        physical.childNodes = [redirect]
        redirect.parentNode = physical
        let leaf = try Element(Tag.valueOf("leaf"), "")
        redirect.childNodes = [leaf]
        leaf.parentNode = redirect

        XCTAssertTrue(leaf.ownerDocument() === logical)
    }

    func testOwnerDocumentStopsAtNearestDocumentAndSupportsSuperOverride() throws {
        let outer = Document("")
        let inner = Document("")
        let leaf = try Element(Tag.valueOf("leaf"), "")
        outer.childNodes = [inner]
        inner.parentNode = outer
        inner.childNodes = [leaf]
        leaf.parentNode = inner

        XCTAssertTrue(leaf.ownerDocument() === inner)
        XCTAssertTrue(inner.ownerDocument() === inner)

        let customDocument = SuperDocument("")
        let customChild = try customDocument.appendElement("div")
        XCTAssertTrue(customChild.ownerDocument() === customDocument)
    }

    func testBuiltInFormElementDoesNotReenterOwnerDocumentRecursively() throws {
        let document = Document("")
        let form = FormElement(try Tag.valueOf("form"), "")
        document.childNodes = [form]
        form.parentNode = document
        let child = try Element(Tag.valueOf("input"), "")
        form.childNodes = [child]
        child.parentNode = form

        XCTAssertTrue(child.ownerDocument() === document)
    }

    func testOutputSettingsRemainLiveAndClonesUseTheirOwnDocument() throws {
        let doc = try SwiftSoup.parse("<div><p>text</p></div>")
        let paragraph = try XCTUnwrap(doc.getElementsByTag("p").first())
        XCTAssertTrue(paragraph.getOutputSettings() === doc.outputSettings())
        let replacement = OutputSettings().prettyPrint(pretty: false).syntax(syntax: .xml)
        doc.outputSettings(replacement)
        XCTAssertTrue(paragraph.getOutputSettings() === replacement)
        let clone = doc.copy() as! Document
        let cloned = try XCTUnwrap(clone.getElementsByTag("p").first())
        XCTAssertTrue(cloned.ownerDocument() === clone)
        XCTAssertTrue(cloned.getOutputSettings() === clone.outputSettings())
        XCTAssertFalse(cloned.getOutputSettings() === replacement)
        XCTAssertEqual(try paragraph.outerHtml(), try cloned.outerHtml())
    }

    func testDetachedDefaultsAreFreshAndMatchDocumentDefaults() throws {
        let detached = try Element(Tag.valueOf("p"), "")
        let first = detached.getOutputSettings()
        let second = detached.getOutputSettings()
        let reference = Document("").outputSettings()
        XCTAssertFalse(first === second)
        XCTAssertEqual(first.prettyPrint(), reference.prettyPrint())
        XCTAssertEqual(first.syntax(), reference.syntax())
        XCTAssertEqual(first.indentAmount(), reference.indentAmount())
        XCTAssertEqual(first.charset(), reference.charset())
        first.prettyPrint(pretty: !reference.prettyPrint())
        XCTAssertEqual(detached.getOutputSettings().prettyPrint(), reference.prettyPrint())
    }

    func testDeepOwnerDocumentLookupIsStackSafe() throws {
        let depth = 12_000
        let document = Document("")
        let leaf = try Element(Tag.valueOf("leaf"), "", skipChildReserve: true)
        var subtree: Element = leaf
        let wrapperTag = try Tag.valueOf("x")
        for _ in 1..<depth {
            let parent = Element(wrapperTag, "", skipChildReserve: true)
            parent.childNodes = [subtree]
            subtree.parentNode = parent
            subtree = parent
        }
        let root = try Element(Tag.valueOf("root"), "", skipChildReserve: true)
        root.childNodes = [subtree]
        subtree.parentNode = root
        document.childNodes = [root]
        root.parentNode = document

        let result = LockedTestValue<Document>()
        let tree = UncheckedSendable(value: (document: document, leaf: leaf))
        let returned = runOnSmallStack {
            if let owner = tree.value.leaf.ownerDocument() {
                result.store(owner)
            }
        }
        guard returned else {
            XCTFail("deep ownerDocument lookup did not return on a 512 KiB stack")
            return
        }
        XCTAssertTrue(result.load() === document)
    }

    private static func withScopedRelease(_ body: () throws -> Void) rethrows {
        #if canImport(ObjectiveC)
        try autoreleasepool(invoking: body)
        #else
        try body()
        #endif
    }

    func testRetainedChildAndAttributesClearBackReferencesOnParentDeinit() throws {
        var retainedChild: Element?
        var retainedGrandchild: Element?
        var retainedAttrs: Attributes?
        try Self.withScopedRelease {
            let doc = try SwiftSoup.parse(
                "<html><body><div class=\"box\"><p id=\"p1\"><span>hi</span></p></div></body></html>",
                "",
                Parser.xmlParser()
            )
            let div = try XCTUnwrap(doc.select("div").first())
            retainedAttrs = div.getAttributes()
            retainedChild = try XCTUnwrap(doc.select("p").first())
            retainedGrandchild = try XCTUnwrap(doc.select("span").first())
            XCTAssertNotNil(retainedChild?.parentNode)
            XCTAssertNotNil(retainedAttrs?.ownerNode)
        }
        XCTAssertNil(retainedChild?.parentNode)
        XCTAssertTrue(retainedGrandchild?.parentNode === retainedChild)
        XCTAssertNil(retainedAttrs?.ownerNode)
        try retainedAttrs?.put("data-after", "ok")
        XCTAssertEqual(retainedAttrs?.get(key: "data-after"), "ok")
    }

    func testDetachedCopyAndSetParentNodeDoNotDangleOnParentDeinit() throws {
        var detachedCopy: Node?
        var manuallyParented: Element?
        try Self.withScopedRelease {
            let tempParent = try Element(Tag.valueOf("div"), "")
            let source = try Element(Tag.valueOf("span"), "")
            detachedCopy = source.copy(parent: tempParent)
            XCTAssertTrue(detachedCopy?.parentNode === tempParent)

            let child = try Element(Tag.valueOf("b"), "")
            try child.setParentNode(tempParent)
            XCTAssertTrue(child.parentNode === tempParent)
            manuallyParented = child
        }
        XCTAssertNil(detachedCopy?.parentNode)
        XCTAssertNil(manuallyParented?.parentNode)
    }

    func testTwoStepCrossDocumentMoveAndEmptyPreserveSourceBuffer() throws {
        let sourceHTML = "<div><p data-k=\"orig\"><span>hello &amp; world</span></p></div>"
        let targetHTML = "<section><article>XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX</article></section>"

        // 1. remove() then appendChild()
        do {
            let oldDoc = try SwiftSoup.parse(sourceHTML)
            let newDoc = try SwiftSoup.parse(targetHTML)
            newDoc.outputSettings().prettyPrint(pretty: false)
            let paragraph = try XCTUnwrap(oldDoc.select("p").first())
            let span = try XCTUnwrap(paragraph.select("span").first())
            try paragraph.remove()
            try XCTUnwrap(newDoc.body()).appendChild(paragraph)
            XCTAssertEqual(span.sourceSliceUTF8().map { String(decoding: $0, as: UTF8.self) }, "<span>hello &amp; world</span>")
            XCTAssertEqual(try span.outerHtml(), "<span>hello &amp; world</span>")
        }

        // 2. empty() then appendChild()
        do {
            let oldDoc = try SwiftSoup.parse(sourceHTML)
            let newDoc = try SwiftSoup.parse(targetHTML)
            newDoc.outputSettings().prettyPrint(pretty: false)
            let div = try XCTUnwrap(oldDoc.select("div").first())
            let paragraph = try XCTUnwrap(div.select("p").first())
            let span = try XCTUnwrap(paragraph.select("span").first())
            div.empty()
            try XCTUnwrap(newDoc.body()).appendChild(paragraph)
            XCTAssertEqual(span.sourceSliceUTF8().map { String(decoding: $0, as: UTF8.self) }, "<span>hello &amp; world</span>")
        }

        // 3. Elements.remove() batch detach then appendChild()
        do {
            let oldDoc = try SwiftSoup.parse(sourceHTML)
            let newDoc = try SwiftSoup.parse(targetHTML)
            newDoc.outputSettings().prettyPrint(pretty: false)
            let ps = try oldDoc.select("p")
            let paragraph = try XCTUnwrap(ps.first())
            let span = try XCTUnwrap(paragraph.select("span").first())
            try ps.remove()
            try XCTUnwrap(newDoc.body()).appendChild(paragraph)
            XCTAssertEqual(span.sourceSliceUTF8().map { String(decoding: $0, as: UTF8.self) }, "<span>hello &amp; world</span>")
        }
    }

    func testDocumentDeinitPreservesSourceBufferAndClearsSelectorResultCache() throws {
        let sourceHTML = "<div><section><p data-k=\"orig\"><span>hello &amp; world</span></p></section><aside>dead</aside></div>"
        let targetHTML = "<main><article>XXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXXX</article></main>"

        var retainedSpan: Element!
        weak var weakDoc: Document?
        weak var weakDeadSibling: Element?
        weak var weakCachedSection: Element?
        do {
            let oldDoc = try SwiftSoup.parse(sourceHTML)
            weakDoc = oldDoc
            _ = try oldDoc.select("section")
            _ = try oldDoc.select("section")
            _ = try oldDoc.select("aside")
            _ = try oldDoc.select("aside")
            weakCachedSection = try oldDoc.select("section").first()
            weakDeadSibling = try oldDoc.select("aside").first()
            retainedSpan = try XCTUnwrap(oldDoc.select("span").first())
        }
        XCTAssertNil(weakDoc)
        XCTAssertNil(weakDeadSibling, "Dead cached sibling must deallocate cleanly with Document")
        XCTAssertNil(weakCachedSection, "Unretained cached ancestor must deallocate cleanly with Document")
        XCTAssertNil(retainedSpan.parentNode)
        XCTAssertEqual(retainedSpan.sourceSliceUTF8().map { String(decoding: $0, as: UTF8.self) }, "<span>hello &amp; world</span>")

        let newDoc = try SwiftSoup.parse(targetHTML)
        newDoc.outputSettings().prettyPrint(pretty: false)
        try XCTUnwrap(newDoc.body()).appendChild(retainedSpan)
        XCTAssertEqual(try retainedSpan.outerHtml(), "<span>hello &amp; world</span>")
    }

    private final class RedirectElement: Element {
        var redirect: Document?
        override func ownerDocument() -> Document? { redirect }
    }

    private final class RedirectDocument: Document {
        var redirect: Document?
        override func ownerDocument() -> Document? { redirect }
    }

    private final class SuperDocument: Document {
        override func ownerDocument() -> Document? { super.ownerDocument() }
    }

    private final class RedirectNode: Node {
        private let redirect: Document

        init(_ redirect: Document) {
            self.redirect = redirect
            super.init(skipChildReserve: true)
        }

        override func ownerDocument() -> Document? { redirect }
    }

}
