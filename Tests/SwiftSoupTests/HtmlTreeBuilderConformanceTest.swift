import XCTest
import SwiftSoup

final class HtmlTreeBuilderConformanceTest: XCTestCase {
    func testHorizontalRuleClosesParagraphBeforeInsertion() throws {
        for settings in [ParseSettings.htmlDefault, .preserveCase] {
            let document = try Parser.htmlParser().settings(settings).parseInput("<p>before<hR>after", "")
            let body = try XCTUnwrap(document.body())

            XCTAssertEqual(body.children().map { $0.tagName().lowercased() }, ["p", "hr"])
            XCTAssertEqual(try body.child(0).text(), "before")
            XCTAssertEqual((body.getChildNodes().last as? TextNode)?.getWholeText(), "after")
        }
    }

    func testHorizontalRuleLeavesFormattingForFollowingText() throws {
        for endTag in ["", "</p>"] {
            let document = try SwiftSoup.parse("<p><b>before\(endTag)<hr>after")
            let body = try XCTUnwrap(document.body())

            XCTAssertEqual(body.children().map { $0.tagName() }, ["p", "hr", "b"], endTag)
            XCTAssertEqual(try body.child(0).text(), "before", endTag)
            XCTAssertEqual(try body.children().last()?.text(), "after", endTag)
        }
    }

    func testHorizontalRuleDoesNotCloseParagraphAcrossButton() throws {
        let document = try SwiftSoup.parse("<p><button>one<hr>two</button>three")
        let rule = try XCTUnwrap(document.select("hr").first())

        XCTAssertEqual(rule.parent()?.tagName(), "button")
        XCTAssertEqual(rule.parent()?.parent()?.tagName(), "p")
    }

    func testButtonStartTagClosesOpenButton() throws {
        let document = try SwiftSoup.parse("<form><button name=a>One<p><b>x<button name=b>Two</button>after</form>")
        let form = try XCTUnwrap(document.select("form").first())
        let buttons = try document.select("button").array()

        XCTAssertEqual(try buttons.map { try $0.attr("name") }, ["a", "b"])
        XCTAssertTrue(buttons[0].parent() === form)
        XCTAssertEqual(try buttons.map { try $0.text() }, ["One x", "Two"])
        XCTAssertEqual(buttons[1].parent()?.tagName(), "b")
        XCTAssertEqual(try form.text(), "One xTwoafter")
    }

    func testButtonStartTagKeepsButtonOutsideScopeOpen() throws {
        let document = try SwiftSoup.parse("<button>One<object><button>Two</button></object>three</button>")
        let buttons = try document.select("button").array()

        XCTAssertEqual(buttons.count, 2)
        XCTAssertEqual(buttons[1].parent()?.tagName(), "object")
        XCTAssertEqual(try buttons[0].text(), "OneTwothree")
    }

    func testNobrStartTagClosesOpenNobr() throws {
        let document = try SwiftSoup.parse("<b><nobr>1<nobr></b><i><nobr>2<nobr></i>3")
        document.outputSettings().prettyPrint(pretty: false)

        XCTAssertEqual(
            try document.body()?.html(),
            "<b><nobr>1</nobr><nobr></nobr></b><nobr><i></i></nobr><i><nobr>2</nobr><nobr></nobr></i><nobr>3</nobr>")
    }

    func testStrayTextInTableIsFosterParented() throws {
        let cases: [(html: String, body: String)] = [
            ("<table>a<tr>b<td>c</td>d</tr>e</table>f",
             "abde<table><tbody><tr><td>c</td></tr></tbody></table>f"),
            ("<p>x</p><table> <tbody>a</tbody> </table>",
             "<p>x</p>a<table> <tbody></tbody> </table>"),
            ("<table>a<i>b</i>c</table>", "a<i>b</i>c<table></table>"),
            ("<table><dt>a<dd>b</table>", "<dt>a</dt><dd>b</dd><table></table>"),
        ]
        for (html, expected) in cases {
            let document = try SwiftSoup.parse(html)
            document.outputSettings().prettyPrint(pretty: false)
            XCTAssertEqual(try document.body()?.html(), expected, html)
            // An edit rebuilds the output from the tree.
            try document.body()?.addClass("k")
            XCTAssertEqual(try document.body()?.html(), expected, html)
            XCTAssertEqual(try document.select("table, tbody, tr").array().map { $0.ownText() }.joined(), "", html)

            document.body()?.empty()
            try document.body()?.append(html)
            XCTAssertEqual(try document.body()?.html(), expected, html)
        }
    }

    func testReconstructedFormattingKeepsFosteredElementInside() throws {
        let document = try SwiftSoup.parse("<table><b><tr><i>x</i></table>")
        document.outputSettings().prettyPrint(pretty: false)

        XCTAssertEqual(try document.body()?.html(), "<b></b><b><i>x</i></b><table><tbody><tr></tr></tbody></table>")
    }

    func testPlaintextClosesParagraphAndKeepsLiteralMarkup() throws {
        let document = try SwiftSoup.parse("<p>before<plaintext>after<b>literal</b>")
        let body = try XCTUnwrap(document.body())
        let plaintext = try XCTUnwrap(document.select("plaintext").first())

        XCTAssertTrue(plaintext.parent() === body)
        XCTAssertEqual(try body.child(0).text(), "before")
        XCTAssertEqual(try plaintext.text(), "after<b>literal</b>")
    }

    func testEmbedReconstructsFormattingAfterParagraph() throws {
        let document = try SwiftSoup.parse("<p><b>before</p><embed>after")
        let embed = try XCTUnwrap(document.select("embed").first())

        XCTAssertEqual(embed.parent()?.tagName(), "b")
        XCTAssertEqual(try embed.parent()?.text(), "after")
    }

    func testHeadingRechecksCurrentElementAfterClosingParagraph() throws {
        let document = try SwiftSoup.parse("<h1><p>one<h2>two")
        let body = try XCTUnwrap(document.body())

        XCTAssertEqual(body.children().map { $0.tagName() }, ["h1", "h2"])
        XCTAssertEqual(try body.child(0).text(), "one")
    }

    func testListItemStartTagsDoNotAddAnEmptyParagraph() throws {
        let cases = [
            ("<ul><li><p>a<li>b</ul>", "<ul><li><p>a</p></li><li>b</li></ul>"),
            ("<ul><li><div><p>a<li>b</ul>", "<ul><li><div><p>a</p></div></li><li>b</li></ul>"),
            ("<dl><dt><p>a<dd><p>b<dt>c</dl>", "<dl><dt><p>a</p></dt><dd><p>b</p></dd><dt>c</dt></dl>"),
            ("<p>a<li>b", "<p>a</p><li>b</li>")
        ]
        for (html, expected) in cases {
            let parser = Parser.htmlParser().settings(ParseSettings(false, false, false))
            let document = try parser.parseInput(html, "")
            document.outputSettings().prettyPrint(pretty: false)
            XCTAssertEqual(try document.body()?.html(), expected, html)
        }
    }

    func testSelectClosesOptionAndGroupBeforeSibling() throws {
        for (separator, expected) in [
            ("<optgroup>", ["optgroup", "optgroup"]),
            ("</optgroup>", ["optgroup", "option"]),
            ("<hr>", ["optgroup", "hr", "option"])
        ] {
            let document = try SwiftSoup.parse("<select><optgroup><option>one\(separator)<option>two</select>")
            let select = try XCTUnwrap(document.select("select").first())

            XCTAssertEqual(select.children().map { $0.tagName() }, expected, separator)
            XCTAssertEqual(try select.child(0).text(), "one", separator)
        }
    }

    func testTableBoundariesCloseSelectAndReprocessCellTokens() throws {
        for separator in ["<td>", "</td><td>", "</tr><tr><td>", "<template></template><td>"] {
            let document = try SwiftSoup.parse("<table><tr><td><select><option>one\(separator)two</tr></table>")
            let cells = try document.select("td")

            XCTAssertEqual(try cells.map { try $0.text() }, ["one", "two"], separator)
            XCTAssertEqual(try document.select("option").text(), "one", separator)
        }
    }

    func testExplicitMixedCaseRubyContainerEndTag() throws {
        let doc = try Parser.htmlParser().settings(.preserveCase)
            .parseInput("<ruby><RTC><rt>a</rt></RTC><rt>b</rt></ruby>", "")
        let ruby = try XCTUnwrap(doc.select("ruby").first())
        XCTAssertEqual(ruby.children().map { $0.tagName() }, ["RTC", "rt"])
    }

    func testRubyAnnotationsRespectImpliedEndTagsAndContainers() throws {
        for settings in [ParseSettings.htmlDefault, .preserveCase] {
            let document = try Parser.htmlParser().settings(settings).parseInput(
                "<ruby><rb>東<rb>京<RTC id='readings'><rt>とう<rt>きょう<rtc><rt>Tokyo</ruby>", ""
            )
            let ruby = try XCTUnwrap(document.select("ruby").first())
            let container = try XCTUnwrap(document.getElementById("readings"))

            XCTAssertEqual(ruby.children().map { $0.tagName().lowercased() }, ["rb", "rb", "rtc", "rtc"])
            XCTAssertEqual(try container.children().map { try $0.text() }, ["とう", "きょう"])
        }
    }

    func testRubyAnnotationTagsAreInsertedOutsideRuby() throws {
        let document = try SwiftSoup.parse("<rp>(</rp><rt>reading</rt><rp>)</rp>")
        let body = try XCTUnwrap(document.body())

        XCTAssertEqual(body.children().map { $0.tagName() }, ["rp", "rt", "rp"])
    }

    func testDialogMainAndSearchStartTagsCloseAnOpenParagraph() throws {
        for tag in ["dialog", "main", "search"] {
            let document = try SwiftSoup.parse("<p id='paragraph'>before<\(tag) id='block'>inside</\(tag)>after")
            let paragraph = try XCTUnwrap(document.getElementById("paragraph"), tag)
            let block = try XCTUnwrap(document.getElementById("block"), tag)

            XCTAssertEqual(try paragraph.text(), "before", tag)
            XCTAssertTrue(block.parent() === document.body(), tag)
        }
    }

    func testDialogMainAndSearchEndTagsCloseThroughNestedDivs() throws {
        for tag in ["dialog", "main", "search"] {
            let document = try SwiftSoup.parse(
                "<\(tag) id='container'><div id='nested'><span>inside</\(tag)><p id='after'>after</p>"
            )
            let container = try XCTUnwrap(document.getElementById("container"), tag)
            let after = try XCTUnwrap(document.getElementById("after"), tag)

            XCTAssertTrue(container.parent() === document.body(), tag)
            XCTAssertTrue(after.parent() === document.body(), tag)
        }
    }

    func testMainAndSearchAreSpecialBoundariesForGenericEndTags() throws {
        for tag in ["main", "search"] {
            let document = try SwiftSoup.parse(
                "<custom-box><\(tag) id='boundary'><span><em>inside</custom-box><p id='after'>after</p>"
            )
            let boundary = try XCTUnwrap(document.getElementById("boundary"), tag)
            let custom = try XCTUnwrap(document.select("custom-box").first(), tag)
            let emphasis = try XCTUnwrap(document.select("em").first(), tag)
            let after = try XCTUnwrap(document.getElementById("after"), tag)

            XCTAssertTrue(boundary.parent() === custom, tag)
            XCTAssertTrue(after.parent() === emphasis, tag)
        }
    }

    func testPreListingAndTextareaIgnoreOneInitialLiteralLineBreak() throws {
        for tag in ["pre", "listing", "textarea"] {
            for trackSource in [false, true] {
                for newline in ["\n", "\r", "\r\n"] {
                    let parser = Parser.htmlParser().settings(ParseSettings(false, false, trackSource))
                    let document = try parser.parseInput("<\(tag) id='target'>\(newline)first</\(tag)>", "")
                    let target = try XCTUnwrap(document.getElementById("target"), tag)
                    XCTAssertEqual(try target.text(trimAndNormaliseWhitespace: false), "first", "\(tag), \(newline.debugDescription), source tracking: \(trackSource)")
                }
            }

            let referenceDocument = try SwiftSoup.parse("<\(tag) id='reference'>&#10;first</\(tag)>")
            let reference = try XCTUnwrap(referenceDocument.getElementById("reference"), tag)
            XCTAssertEqual(try reference.text(trimAndNormaliseWhitespace: false), "first", "character reference: \(tag)")
        }

        let carriageReturnReference = try SwiftSoup.parse("<pre id='target'>&#13;first</pre>")
        let target = try XCTUnwrap(carriageReturnReference.getElementById("target"))
        XCTAssertEqual(try target.text(trimAndNormaliseWhitespace: false), "\rfirst")
    }

    func testACommentBeforeTheFirstCharacterTokenPreventsSkippingLaterLineBreak() throws {
        let document = try SwiftSoup.parse("<pre id='target'><!-- comment -->\nfirst</pre>")
        let target = try XCTUnwrap(document.getElementById("target"))

        XCTAssertEqual(try target.text(trimAndNormaliseWhitespace: false), "\nfirst")
    }

    func testFramesetReplacesBodyWhileFramesetOk() throws {
        for (pretty, expected) in [
            (true, "<html><head></head><frameset><frame src=\"foo\" /></frameset></html>"),
            (false, "<html><head></head><frameset><frame src=foo></frameset></html>")
        ] {
            let doc = try SwiftSoup.parse("<div><frameset><frame src=foo></frameset>")
            doc.outputSettings().prettyPrint(pretty: pretty)
            XCTAssertEqual(expected, TextUtil.stripNewlines(try doc.html()))
            XCTAssertEqual(0, try doc.select("body, div").size())
        }

        let preserved = try Parser.htmlParser().settings(.preserveCase)
            .parseInput("<DIV><FRAMESET><FRAME src=foo></FRAMESET>", "")
        preserved.outputSettings().prettyPrint(pretty: false)
        XCTAssertEqual("<html><head></head><frameset><frame src=foo></frameset></html>", try preserved.html().lowercased())
        XCTAssertEqual(0, try preserved.select("body, div").size())

        let explicitHtml = try SwiftSoup.parse("<html><head></head><div><frameset><frame src=foo></frameset></html>")
        explicitHtml.outputSettings().prettyPrint(pretty: false)
        XCTAssertEqual("<html><head></head><frameset><frame src=foo></frameset></html>", try explicitHtml.outerHtml())
        XCTAssertEqual(0, try explicitHtml.select("body, div").size())
    }

    func testIgnoresFramesetAfterBodyContentAndInFragments() throws {
        let afterParagraph = try SwiftSoup.parse("<p>One</p><frameset><frame src=foo></frameset>")
        XCTAssertEqual("<p>One</p>", TextUtil.stripNewlines(try XCTUnwrap(afterParagraph.body()).html()))
        XCTAssertEqual(0, try afterParagraph.select("frameset, frame").size())

        for pretty in [true, false] {
            let doc = try SwiftSoup.parse("<div><p>One</p><frameset><frame src=foo></frameset></div>")
            doc.outputSettings().prettyPrint(pretty: pretty)
            let div = try XCTUnwrap(doc.select("div").first())
            XCTAssertEqual("<div><p>One</p></div>", try TextUtil.stripNewlines(div.outerHtml()))
            XCTAssertEqual(0, try doc.select("frameset, frame").size())
        }

        let explicitBody = try SwiftSoup.parse("<html><head></head><body><frameset><frame src=foo></frameset></body></html>")
        explicitBody.outputSettings().prettyPrint(pretty: false)
        XCTAssertEqual("<body></body>", try XCTUnwrap(explicitBody.body()).outerHtml())
        XCTAssertEqual(0, try explicitBody.select("frameset, frame").size())

        let fragment = try SwiftSoup.parseBodyFragment("<div><frameset><frame src=foo></frameset></div>", "")
        XCTAssertEqual(0, try fragment.select("frameset, frame").size())
        XCTAssertEqual(1, try fragment.select("div").size())
    }

    func testConvertsImageToImgInBodyAndSvgIntegrationPoints() throws {
        let doc = try SwiftSoup.parse("<body><image src=foo><svg><image /></svg></body>")
        XCTAssertEqual("<img src=\"foo\" /><svg><image></image></svg>", TextUtil.stripNewlines(try XCTUnwrap(doc.body()).html()))
        XCTAssertEqual("img", try doc.select("[src=foo]").first()?.tagName())
        doc.outputSettings().prettyPrint(pretty: false)
        XCTAssertEqual("<img src=\"foo\" />", try doc.select("img").first()?.outerHtml())

        let inDiv = try SwiftSoup.parse("<div><image src=foo></div>")
        inDiv.outputSettings().prettyPrint(pretty: false)
        XCTAssertEqual("<div><img src=\"foo\" /></div>", try XCTUnwrap(inDiv.select("div").first()).outerHtml())

        let explicitBody = try SwiftSoup.parse("<html><head></head><body><image src=foo></body></html>")
        explicitBody.outputSettings().prettyPrint(pretty: false)
        XCTAssertEqual("<img src=\"foo\" />", try XCTUnwrap(explicitBody.body()).html())
        XCTAssertEqual("<html><head></head><body><img src=\"foo\" /></body></html>", try explicitBody.outerHtml())

        for integrationTag in ["foreignObject", "desc"] {
            let svgDoc = try SwiftSoup.parse("<svg><\(integrationTag)><image src=foo>after</\(integrationTag)></svg>")
            svgDoc.outputSettings().prettyPrint(pretty: false)
            let img = try XCTUnwrap(svgDoc.select("img").first(), integrationTag)
            XCTAssertEqual("foo", try img.attr("src"), integrationTag)
            XCTAssertEqual(integrationTag.lowercased(), img.parent()?.tagName().lowercased(), integrationTag)
            XCTAssertEqual(0, try svgDoc.select("image").size(), integrationTag)
            XCTAssertEqual("after", (img.nextSibling() as? TextNode)?.getWholeText(), integrationTag)
        }

        let inTable = try SwiftSoup.parse("<table><image src=foo></table>")
        inTable.outputSettings().prettyPrint(pretty: false)
        XCTAssertEqual("<img src=\"foo\" /><table></table>", try XCTUnwrap(inTable.body()).html())

        let disablesFrameset = try SwiftSoup.parse("<image src=foo><frameset><frame src=bar></frameset>")
        disablesFrameset.outputSettings().prettyPrint(pretty: false)
        XCTAssertEqual("<img src=\"foo\" />", try XCTUnwrap(disablesFrameset.body()).html())
        XCTAssertEqual(0, try disablesFrameset.select("frameset, frame").size())
    }
}
