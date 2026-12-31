//
//  AttributeTest.swift
//  SwifSoup
//
//  Created by Nabil Chatbi on 07/10/16.
//

import XCTest
@testable import SwiftSoup
class AttributeTest: XCTestCase {
    func testHTMLAttributeUpdatesPreserveKeySpellingAndPosition() throws {
        for padding in [0, 20] {
            let extra = (0..<padding).map { "k\($0)=v" }.joined(separator: " ")
            let doc = try Parser.htmlParser().settings(.preserveCase).parseInput(
                "<p ID=before Data-Label=old \(extra)>text</p>", ""
            )
            let p = try XCTUnwrap(doc.getElementById("before"))
            XCTAssertTrue(try doc.select("[data-label=old]").first() === p)
            try p.attr("id", "after")
            try doc.select("p").attr("DATA-LABEL", "new")

            XCTAssertEqual(try p.attr("ID"), "after")
            XCTAssertEqual(try p.attr("data-label"), "new")
            XCTAssertNil(try doc.getElementById("before"))
            XCTAssertTrue(try doc.getElementById("after") === p)
            XCTAssertTrue(try doc.select("[data-label=new]").first() === p)
            let attributes = try XCTUnwrap(p.getAttributes()).asList()
            XCTAssertEqual(attributes.count, padding + 2)
            XCTAssertEqual(attributes.prefix(2).map { $0.getKey() }, ["ID", "Data-Label"])
        }
    }

    func testUppercaseWriteUpdatesNormalizedHTMLKey() throws {
        let doc = try SwiftSoup.parse("<a href=old>link</a>")
        let link = try XCTUnwrap(doc.select("a").first())
        try link.attr(Array("HREF".utf8), Array("new".utf8))
        XCTAssertEqual(try link.attr("href"), "new")
        XCTAssertEqual(try link.outerHtml(), "<a href=\"new\">link</a>")
    }

    func testBooleanAndValueSettersUpdatePreservedHTMLKeys() throws {
        let doc = try Parser.htmlParser().settings(.preserveCase).parseInput(
            "<input DISABLED=disabled VaLuE=old>", ""
        )
        let input = try XCTUnwrap(doc.select("input").first())
        try input.val("new")
        try input.attr("disabled", true)
        XCTAssertEqual(try input.val(), "new")
        XCTAssertEqual(try input.attr("disabled"), "")
        XCTAssertEqual(input.getAttributes()?.size(), 2)
        try input.attr(Array("DisAbled".utf8), false)
        XCTAssertFalse(input.hasAttr("disabled"))
        XCTAssertEqual(input.getAttributes()?.asList().map { $0.getKey() }, ["VaLuE"])
    }

    func testClassEditsUseTheAttributeReadBySelectors() throws {
        let doc = try Parser.htmlParser().settings(.preserveCase).parseInput("<p CLASS='one two'>x</p>", "")
        let p = try XCTUnwrap(doc.select(".one").first())
        try p.removeClass("one").addClass("three").toggleClass("two")
        XCTAssertEqual(try p.className(), "three")
        XCTAssertTrue(try doc.select(".one").isEmpty())
        XCTAssertTrue(try doc.select(".three").first() === p)
        try p.classNames(OrderedSet(sequence: ["four", "five"]))
        XCTAssertEqual(try p.attr("class"), "four five")
        XCTAssertEqual(try p.outerHtml(), "<p CLASS=\"four five\">x</p>")
        try p.removeClass("four").removeClass("five")
        XCTAssertEqual(try p.outerHtml(), "<p>x</p>")
    }

    func testXMLAndForeignAttributeWritesKeepDistinctSpellings() throws {
        let xml = try Parser.xmlParser().parseInput(
            "<root><node A='upper'/><p xmlns='http://www.w3.org/1999/xhtml' A='upper'/></root>", ""
        )
        let html = try SwiftSoup.parse("<svg viewBox='upper'></svg>")
        let svg = try XCTUnwrap(html.select("svg").first())
        try svg.attr("viewbox", "lower")
        XCTAssertEqual(svg.getAttributes()?.get(key: "viewBox"), "upper")
        XCTAssertEqual(svg.getAttributes()?.get(key: "viewbox"), "lower")
        let root = try XCTUnwrap(xml.select("root").first())
        XCTAssertEqual(root.children().size(), 2)
        for child in root.children() {
            try child.attr("a", "lower")
            XCTAssertEqual(child.getAttributes()?.get(key: "A"), "upper")
            XCTAssertEqual(child.getAttributes()?.get(key: "a"), "lower")
        }
    }

    func testCreatedXMLChildrenKeepAttributeCaseAfterDetachment() throws {
        let doc = try Parser.xmlParser().parseInput("<root/>", "")
        let parent = try doc.createElement("p")
        let root = try XCTUnwrap(doc.select("root").first())
        for child in [try parent.appendElement("a"), try root.prependElement("b")] {
            try child.remove()
            try child.attr("A", "upper").attr("a", "lower")
            XCTAssertEqual(child.getAttributes()?.get(key: "A"), "upper")
            XCTAssertEqual(child.getAttributes()?.get(key: "a"), "lower")
        }
    }

    func testDetachedAndClonedXHTMLKeepXMLAttributeNames() throws {
        let doc = try Parser.xmlParser().parseInput("<p xmlns='http://www.w3.org/1999/xhtml' A='one'/>", "")
        let p = try XCTUnwrap(doc.select("p").first())
        let clone = try XCTUnwrap(p.copy() as? Element)
        let created = try doc.createElement("p").attr("A", "one")
        try p.remove()
        for element in [p, clone, created] {
            try element.attr("a", "two")
            XCTAssertEqual(element.getAttributes()?.get(key: "A"), "one")
            XCTAssertEqual(element.getAttributes()?.get(key: "a"), "two")
        }
    }

    func testHTMLWriteTargetsFirstCaseVariantWithoutMergingRawAttributes() throws {
        let p = try Document("").createElement("p")
        let attributes = try XCTUnwrap(p.getAttributes())
        try attributes.put("TITLE", "first")
        try attributes.put("title", "second")
        try p.attr("title", "updated")

        XCTAssertEqual(try p.attr("title"), "updated")
        XCTAssertEqual(attributes.get(key: "TITLE"), "updated")
        XCTAssertEqual(attributes.get(key: "title"), "second")
    }

    func testHtml() throws {
        let attr = try Attribute(key: "key", value: "value &")
        XCTAssertEqual("key=\"value &amp;\"", attr.html())
        XCTAssertEqual(attr.html(), attr.toString())
    }

    func testWithSupplementaryCharacterInAttributeKeyAndValue() throws {
        let string =  "135361"
        let attr = try Attribute(key: string, value: "A" + string + "B")
        XCTAssertEqual(string + "=\"A" + string + "B\"", attr.html())
        XCTAssertEqual(attr.html(), attr.toString())
    }

    func testRemoveCaseSensitive() throws {
        let atteibute: Attributes = Attributes()
        try atteibute.put("Tot", "a&p")
        try atteibute.put("tot", "one")
        try atteibute.put("Hello", "There")
        try atteibute.put("hello", "There")
        try atteibute.put("data-name", "Jsoup")

        XCTAssertEqual(5, atteibute.size())
        try atteibute.remove(key: "Tot")
        try atteibute.remove(key: "Hello")
        XCTAssertEqual(3, atteibute.size())
        XCTAssertTrue(atteibute.hasKey(key: "tot"))
        XCTAssertFalse(atteibute.hasKey(key: "Tot"))
    }

    func testSliceBackedAttributeMaterialization() throws {
        let key = "href".utf8Array
        let value = "/one?x=1&y=2".utf8Array
        let attr = try Attribute(keySlice: key[...], valueSlice: value[...])
        XCTAssertEqual("href", attr.getKey())
        XCTAssertEqual("/one?x=1&y=2", attr.getValue())
        XCTAssertEqual("href=\"/one?x=1&amp;y=2\"", attr.html())

        let old = attr.setValue(value: "two".utf8Array)
        XCTAssertEqual(value, old)
        XCTAssertEqual("two", attr.getValue())
        try attr.setKey(key: "HREF")
        XCTAssertEqual("HREF", attr.getKey())
    }

    func testSliceBackedBooleanAttributeHtml() throws {
        let attr = try BooleanAttribute(keySlice: "disabled".utf8Array[...])
        let out = Document([]).outputSettings()
        let sb = StringBuilder()
        attr.html(accum: sb, out: out)
        XCTAssertEqual("disabled", sb.toString())
    }

    func testCrossoriginWithoutValueCollapsesInOutput() throws {
        // <script crossorigin> is parsed as a BooleanAttribute and should round-trip without =""
        let html = "<script crossorigin src=\"app.js\"></script>"
        let doc = try SwiftSoup.parse(html)
        let script = try doc.select("script").first()!

        XCTAssertTrue(try script.hasAttr("crossorigin"))
        let output = try script.outerHtml()
        XCTAssertTrue(output.contains("crossorigin"))
        XCTAssertFalse(output.contains("crossorigin=\"\""))
    }

    func testCrossoriginEmptyValueCollapsesInOutput() throws {
        // <script crossorigin=""> should also collapse to <script crossorigin> because
        // crossorigin is in the boolean attributes list
        let html = "<script crossorigin=\"\" src=\"app.js\"></script>"
        let doc = try SwiftSoup.parse(html)
        let script = try doc.select("script").first()!

        let output = try script.outerHtml()
        XCTAssertTrue(output.contains("crossorigin"))
        XCTAssertFalse(output.contains("crossorigin=\"\""))
    }

    func testCrossoriginWithValuePreservesValue() throws {
        let html = "<script crossorigin=\"use-credentials\" src=\"app.js\"></script>"
        let doc = try SwiftSoup.parse(html)
        let script = try doc.select("script").first()!

        XCTAssertEqual("use-credentials", try script.attr("crossorigin"))
    }

    func testCrossoriginSetProgrammaticallyCollapsesWhenEmpty() throws {
        let doc = try SwiftSoup.parse("<script src=\"app.js\"></script>")
        let script = try doc.select("script").first()!
        try script.attr("crossorigin", "")

        let output = try script.outerHtml()
        XCTAssertTrue(output.contains("crossorigin"))
        XCTAssertFalse(output.contains("crossorigin=\"\""))
    }
}
