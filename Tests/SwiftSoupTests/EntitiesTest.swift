//
//  EntitiesTest.swift
//  SwiftSoup
//
//  Created by Nabil Chatbi on 09/10/16.
//

import Foundation
import XCTest
import SwiftSoup

class EntitiesTest: XCTestCase {

	func testEscape() throws {
		let text = "Hello &<> Å å π 新 there ¾ © »"

		let escapedAscii = Entities.escape(text, OutputSettings().encoder(String.Encoding.ascii).escapeMode(Entities.EscapeMode.base))
		let escapedAsciiFull = Entities.escape(text, OutputSettings().charset(String.Encoding.ascii).escapeMode(Entities.EscapeMode.extended))
		let escapedAsciiXhtml = Entities.escape(text, OutputSettings().charset(String.Encoding.ascii).escapeMode(Entities.EscapeMode.xhtml))
		let escapedUtfFull = Entities.escape(text, OutputSettings().charset(String.Encoding.utf8).escapeMode(Entities.EscapeMode.extended))
        let escapedUtfFull2 = Entities.escape(text)
		let escapedUtfMin = Entities.escape(text, OutputSettings().charset(String.Encoding.utf8).escapeMode(Entities.EscapeMode.xhtml))

		XCTAssertEqual("Hello &amp;&lt;&gt; &Aring; &aring; &#x3c0; &#x65b0; there &frac34; &copy; &raquo;", escapedAscii)
		XCTAssertEqual("Hello &amp;&lt;&gt; &angst; &aring; &pi; &#x65b0; there &frac34; &copy; &raquo;", escapedAsciiFull)
		XCTAssertEqual("Hello &amp;&lt;&gt; &#xc5; &#xe5; &#x3c0; &#x65b0; there &#xbe; &#xa9; &#xbb;", escapedAsciiXhtml)
		XCTAssertEqual("Hello &amp;&lt;&gt; Å å π 新 there ¾ © »", escapedUtfFull)
        XCTAssertEqual("Hello &amp;&lt;&gt; Å å π 新 there ¾ © »", escapedUtfFull2)
		XCTAssertEqual("Hello &amp;&lt;&gt; Å å π 新 there ¾ © »", escapedUtfMin)
		// odd that it's defined as aring in base but angst in full

		// round trip
		XCTAssertEqual(text, try Entities.unescape(escapedAscii))
		XCTAssertEqual(text, try Entities.unescape(escapedAsciiFull))
		XCTAssertEqual(text, try Entities.unescape(escapedAsciiXhtml))
		XCTAssertEqual(text, try Entities.unescape(escapedUtfFull))
        XCTAssertEqual(text, try Entities.unescape(escapedUtfFull2))
		XCTAssertEqual(text, try Entities.unescape(escapedUtfMin))
	}

	func testXhtml() {
		//let text = "&amp; &gt; &lt; &quot;";
		XCTAssertEqual(UnicodeScalar(38), Entities.EscapeMode.xhtml.codepointForName("amp"))
		XCTAssertEqual(UnicodeScalar(62), Entities.EscapeMode.xhtml.codepointForName("gt"))
		XCTAssertEqual(UnicodeScalar(60), Entities.EscapeMode.xhtml.codepointForName("lt"))
		XCTAssertEqual(UnicodeScalar(34), Entities.EscapeMode.xhtml.codepointForName("quot"))

		XCTAssertEqual("amp", Entities.EscapeMode.xhtml.nameForCodepoint(UnicodeScalar(38)!))
		XCTAssertEqual("gt", Entities.EscapeMode.xhtml.nameForCodepoint(UnicodeScalar(62)!))
		XCTAssertEqual("lt", Entities.EscapeMode.xhtml.nameForCodepoint(UnicodeScalar(60)!))
		XCTAssertEqual("quot", Entities.EscapeMode.xhtml.nameForCodepoint(UnicodeScalar(34)!))
	}

	func testGetByName() {
		//XCTAssertEqual("≫⃒", Entities.getByName(name: "nGt"));//todo:nabil same codepoint 8811 in java but charachters different
		//XCTAssertEqual("fj", Entities.getByName(name: "fjlig"));
		XCTAssertEqual("≫", Entities.getByName(name: "gg"))
		XCTAssertEqual("©", Entities.getByName(name: "copy"))
	}

	func testEscapeSupplementaryCharacter() {
		let text: String = "𡃁"
		let escapedAscii: String = Entities.escape(text, OutputSettings().charset(.ascii).escapeMode(Entities.EscapeMode.base))
		XCTAssertEqual("&#x210c1;", escapedAscii)
		let escapedUtf: String = Entities.escape(text, OutputSettings().charset(.utf8).escapeMode(Entities.EscapeMode.base))
		XCTAssertEqual(text, escapedUtf)
	}

	func testNotMissingMultis() throws {
		let text: String = "&nparsl;"
		let un: String = "\u{2AFD}\u{20E5}"
		XCTAssertEqual(un, try Entities.unescape(text))
	}

	func testEscapeExtendedDoesNotUseMultiCodepointNames() throws {
		// &nvle; is ≤ followed by U+20D2 and &caps; is ∩ followed by U+FE00, so they can't stand for ≤ or ∩ alone
		let text: String = "a ≤ b ≥ c ∩ d ∪ e ⊂ f ∠ g"
		let escaped: String = Entities.escape(text, OutputSettings().charset(.ascii).escapeMode(Entities.EscapeMode.extended))
		XCTAssertEqual("a &leq; b &geq; c &cap; d &cup; e &subset; f &angle; g", escaped)
		XCTAssertEqual(text, try Entities.unescape(escaped))
	}

	func testExtendedNameForCodepointDecodesToThatCodepoint() {
		for value in 0...0x1FFFF {
			guard let scalar = UnicodeScalar(value),
				  let name = Entities.EscapeMode.extended.nameForCodepoint(scalar) else { continue }
			XCTAssertEqual([scalar.value], Entities.getByName(name: name)?.unicodeScalars.map { $0.value }, "&\(name);")
		}
	}

	func testnotMissingSupplementals() throws {
		let text: String = "&npolint; &qfr;"
		let un: String = "⨔ 𝔮"//+"\u{D835}\u{DD2E}" // 𝔮
		XCTAssertEqual(un, try Entities.unescape(text))
	}

	func testUnescape() throws {
		let text: String = "Hello &AElig; &amp;&LT&gt; &reg &angst; &angst &#960; &#960 &#x65B0; there &! &frac34; &copy; &COPY;"
		XCTAssertEqual("Hello Æ &<> ® Å &angst π π 新 there &! ¾ © ©", try Entities.unescape(text))

		XCTAssertEqual("&0987654321; &unknown", try Entities.unescape("&0987654321; &unknown"))
	}

	func testStrictUnescape() throws { // for attributes, enforce strict unescaping (must look like &#xxx; , not just &#xxx)
//        let text: String = "&a"
//        XCTAssertEqual("&a", try Entities.unescape(string: text, strict: true))
//        let text2: String = "&amp" // accepted as a "base" form entity, unlike "extended" forms
//        XCTAssertEqual("&", try Entities.unescape(string: text2, strict: true))
		let text3: String = "Hello &amp= &amp;"
		XCTAssertEqual("Hello &amp= &", try Entities.unescape(string: text3, strict: true))
		XCTAssertEqual("Hello &= &", try Entities.unescape(text3))
		XCTAssertEqual("Hello &= &", try Entities.unescape(string: text3, strict: false))
	}

	func testCaseSensitive() throws {
		let unescaped: String = "Ü ü & &"
		XCTAssertEqual("&Uuml; &uuml; &amp; &amp;",
		             Entities.escape(unescaped, OutputSettings().charset(.ascii).escapeMode(Entities.EscapeMode.extended)))

		let escaped: String = "&Uuml; &uuml; &amp; &AMP"
		XCTAssertEqual("Ü ü & &", try Entities.unescape(escaped))
	}

	func testQuoteReplacements() throws {
		let escaped: String = "&#92; &#36;"
		let unescaped: String = "\\ $"

		XCTAssertEqual(unescaped, try Entities.unescape(escaped))
	}

	func testLetterDigitEntities() throws {
		let html: String = "<p>&sup1;&sup2;&sup3;&frac14;&frac12;&frac34;</p>"
		let doc: Document = try SwiftSoup.parse(html)
		doc.outputSettings().charset(.ascii)
		let p: Element = try doc.select("p").first()!
		XCTAssertEqual("&sup1;&sup2;&sup3;&frac14;&frac12;&frac34;", try p.html())
		XCTAssertEqual("¹²³¼½¾", try p.text())
		doc.outputSettings().charset(.utf8)
		XCTAssertEqual("¹²³¼½¾", try p.html())
	}

	func testNoSpuriousDecodes() throws {
		let string: String = "http://www.foo.com?a=1&num_rooms=1&children=0&int=VA&b=2"
		XCTAssertEqual(string, try Entities.unescape(string))
	}

	func testUscapesGtInXmlAttributesButNotInHtml() throws {
		// https://github.com/jhy/jsoup/issues/528 - < is OK in HTML attribute values, but not in XML

		let docHtml: String = "<a title='<p>One</p>'>One</a>"
		let doc: Document = try SwiftSoup.parse(docHtml)
		let element: Element = try doc.select("a").first()!

		doc.outputSettings().escapeMode(Entities.EscapeMode.base)
		XCTAssertEqual("<a title=\"<p>One</p>\">One</a>", try element.outerHtml())

		doc.outputSettings().escapeMode(Entities.EscapeMode.xhtml)
		XCTAssertEqual("<a title=\"&lt;p>One&lt;/p>\">One</a>", try  element.outerHtml())
	}

	func testNbspEscapedWhenOnlySpecialChar() {
		// When nbsp is the only special character present, the fast-path needsEscape
		// check must still detect it and escape it (not output raw U+00A0 bytes).
		let text = "hello\u{A0}world"

		// Default: UTF-8, extended mode → &nbsp;
		XCTAssertEqual("hello&nbsp;world", Entities.escape(text))

		// Base mode, UTF-8 → &nbsp;
		let base = OutputSettings().charset(.utf8).escapeMode(Entities.EscapeMode.base)
		XCTAssertEqual("hello&nbsp;world", Entities.escape(text, base))

		// XHTML mode, UTF-8 → &#xa0;
		let xhtml = OutputSettings().charset(.utf8).escapeMode(Entities.EscapeMode.xhtml)
		XCTAssertEqual("hello&#xa0;world", Entities.escape(text, xhtml))

		// ASCII charset → should also escape
		let ascii = OutputSettings().charset(.ascii).escapeMode(Entities.EscapeMode.base)
		XCTAssertEqual("hello&nbsp;world", Entities.escape(text, ascii))
	}

	func testNbspPreservedThroughParseAndSerialize() throws {
		// Round-trip: parse HTML containing &nbsp;, then serialize back.
		// The output must contain the &nbsp; entity, not raw U+00A0 bytes.
		let html = "<p>hello&nbsp;world</p>"
		let doc = try SwiftSoup.parse(html)
		let p = try doc.select("p").first()!
		let output = try p.html()

		XCTAssertEqual("hello&nbsp;world", output)
		XCTAssertFalse(output.contains("\u{A0}"), "Output should not contain raw U+00A0")
	}

	func testMultipleNbspEscaped() {
		// Multiple nbsp characters, no other special chars
		let text = "a\u{A0}b\u{A0}c"
		XCTAssertEqual("a&nbsp;b&nbsp;c", Entities.escape(text))
	}

	func testEscapesCharactersMissingFromCharset() throws {
		let html = "<p title=\"é€\">é€ Привет 😀</p>"
		let expected: [(String.Encoding, String)] = [
			(.isoLatin1, "<p title=\"é&#x20ac;\">é&#x20ac; &#x41f;&#x440;&#x438;&#x432;&#x435;&#x442; &#x1f600;</p>"),
			(.windowsCP1252, "<p title=\"é€\">é€ &#x41f;&#x440;&#x438;&#x432;&#x435;&#x442; &#x1f600;</p>"),
			(.windowsCP1251, "<p title=\"&eacute;€\">&eacute;€ Привет &#x1f600;</p>"),
		]
		for (charset, output) in expected {
			let doc = try SwiftSoup.parse(html)
			doc.outputSettings().prettyPrint(pretty: false).charset(charset)
			let result = try doc.body()!.html()
			XCTAssertEqual(output, result)
			XCTAssertNotNil(result.data(using: charset))
		}
	}
}
