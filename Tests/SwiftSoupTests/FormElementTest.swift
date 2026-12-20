//
//  FormElementTest.swift
//  SwiftSoup
//
//  Created by Nabil Chatbi on 09/11/16.
//

import XCTest
import SwiftSoup

class FormElementTest: XCTestCase {
	private func controlIDs(_ document: Document, _ selector: String) throws -> [String] {
		let form = try XCTUnwrap(document.select(selector).first() as? FormElement)
		return form.elements().map { $0.id() }
	}

	func testExplicitFormOwnerOverridesAncestryInTreeOrder() throws {
		let html = """
			<input id=before form=b>
			<form id=a><input id=implicit><button id=override form=b></button>
			<input id=missing form=unknown><input id=empty form=""></form>
			<form id=b><select id=inside></select><input id=same form=b><input id=last></form>
			<textarea id=after form=b></textarea>
			"""
		for document in [try SwiftSoup.parse(html), try Parser.parseBodyFragment(html, "")] {
			XCTAssertEqual(try controlIDs(document, "#a"), ["implicit"])
			XCTAssertEqual(try controlIDs(document, "#b"), ["before", "override", "inside", "same", "last", "after"])
		}
	}

	func testFormReferenceRequiresFirstExactIDToBeAForm() throws {
		let html = """
			<div id=taken></div><form id=taken class=shadowed></form>
			<form id=Owner class=first></form><form id=Owner class=second></form>
			<input form=taken><input form=owner><input form=" Owner "><input id=match FORM=Owner>
			"""
		let document = try Parser.htmlParser().settings(.preserveCase).parseInput(html, "")
		XCTAssertEqual(try controlIDs(document, ".shadowed"), [])
		XCTAssertEqual(try controlIDs(document, ".first"), ["match"])
		XCTAssertEqual(try controlIDs(document, ".second"), [])
	}

	func testFormOwnersIgnoreTemplateContentsAndForeignControls() throws {
		let document = try SwiftSoup.parse("""
			<template><div id=f></div><input form=f id=inert></template>
			<form id=f><svg><input id=foreign /></svg><input id=live></form>
			<input id=external form=f>
			""")
		XCTAssertEqual(try controlIDs(document, "form"), ["live", "external"])
	}

	func testClonedFormUsesControlsFromItsOwnDocument() throws {
		let original = try SwiftSoup.parse("<input form=f id=x><form id=f><input id=y></form>")
		let clone = try XCTUnwrap(original.copy() as? Document)
		let form = try XCTUnwrap(clone.select("form").first() as? FormElement)
		XCTAssertEqual(form.elements().map { $0.id() }, ["x", "y"])
		XCTAssertTrue(form.elements().first() === (try clone.getElementById("x")))
	}

	func testExplicitOwnerDoesNotRetainAnAncestorControl() throws {
		weak var releasedForm: FormElement?
		do {
			let document = try SwiftSoup.parse("<fieldset form=f><form id=f></form></fieldset>")
			let form = try XCTUnwrap(document.select("form").first() as? FormElement)
			let fieldset = try XCTUnwrap(document.select("fieldset").first())
			XCTAssertTrue(form.elements().first() === fieldset)
			releasedForm = form
		}
		XCTAssertNil(releasedForm)
	}

	func testParsingFragmentDoesNotAssociateDetachedControlsWithContextForm() throws {
		let doc = try SwiftSoup.parse("<form id=f><div id=host></div></form>")
		let host = try XCTUnwrap(doc.getElementById("host"))
		let fragment = try Parser.parseFragment("<input id=x>", host, [])
		XCTAssertEqual(try controlIDs(doc, "#f"), [])
		try host.insertChildren(0, fragment)
		XCTAssertEqual(try controlIDs(doc, "#f"), ["x"])
		try fragment[0].remove()
		XCTAssertEqual(try controlIDs(doc, "#f"), [])
	}

	func testProgrammaticNestedFormStopsImplicitAssociation() throws {
		let doc = try SwiftSoup.parse("<form id=outer></form>")
		let outer = try XCTUnwrap(doc.getElementById("outer") as? FormElement)
		let inner = try outer.appendElement("form")
		try inner.appendElement("input")
		try inner.append("<button>Submit</button>")
		XCTAssertTrue(outer.elements().isEmpty())
	}

	func testRetainedControlListReflectsManualAdditions() throws {
		let doc = try SwiftSoup.parse("<form id=f><input id=x></form><input id=y>")
		let form = try XCTUnwrap(doc.getElementById("f") as? FormElement)
		let y = try XCTUnwrap(doc.getElementById("y"))
		let first = form.elements()
		let second = form.elements()
		form.addElement(y)
		second.add(0, y)
		XCTAssertEqual(first.map { $0.id() }, ["y", "x", "y"])
		XCTAssertEqual(second.map { $0.id() }, ["y", "x", "y"])
		XCTAssertEqual(form.elements().map { $0.id() }, ["y", "x", "y"])
	}

	func testReplacingFormContentsReleasesEarlierControls() throws {
		let doc = try SwiftSoup.parse("<form id=f></form>")
		let form = try XCTUnwrap(doc.getElementById("f") as? FormElement)
		try form.html("<input id=old>")
		weak var old = form.elements().first()
		XCTAssertNotNil(old)
		try form.html("<input id=new>")
		XCTAssertEqual(form.elements().map { $0.id() }, ["new"])
		XCTAssertNil(old)
	}

	func testFosteredControlLosesAssociationAfterDetachment() throws {
		let doc = try SwiftSoup.parse("<table><form id=f><tr><td><input id=x></td></tr></form></table>")
		let control = try XCTUnwrap(doc.getElementById("x"))
		XCTAssertEqual(try controlIDs(doc, "#f"), ["x"])
		try control.remove()
		XCTAssertEqual(try controlIDs(doc, "#f"), [])
		try doc.body()?.appendChild(control)
		XCTAssertEqual(try controlIDs(doc, "#f"), [])
	}

	func testAppendedControlsResolveAgainstDestinationOnlyForDOMEdits() throws {
		let document = try SwiftSoup.parse("<form id=a></form><form id=b></form>")
		let host = try XCTUnwrap(document.getElementById("a"))
		let fragment = try Parser.parseFragment("<input id=detached form=b>", host, [])
		XCTAssertEqual(fragment.count, 1)
		XCTAssertEqual(try controlIDs(document, "#b"), [])

		try host.append("<input id=first><input id=other form=b><input id=second form=a><input id=third>")
		XCTAssertEqual(try controlIDs(document, "#a"), ["first", "second", "third"])
		XCTAssertEqual(try controlIDs(document, "#b"), ["other"])
	}

	func testReusedParserResolvesDecodedFormIDsWithinEachDocument() throws {
		let parser = Parser.htmlParser().settings(ParseSettings(false, false, false))
		let first = try parser.parseInput("<input id=x form='a&amp;b'><form id='a&#38;b'></form>", "")
		let second = try parser.parseInput("<form id='a&amp;b'></form><input id=y form='a&amp;b'>", "")
		XCTAssertEqual(try controlIDs(first, "form"), ["x"])
		XCTAssertEqual(try controlIDs(second, "form"), ["y"])
	}

	func testExternalControlsFollowDocumentOrderAfterInsertion() throws {
		let document = try SwiftSoup.parse("<form id=f><input id=inside></form><input id=after form=f>")
		let form = try XCTUnwrap(document.select("form").first() as? FormElement)
		try form.before("<input id=before form=f>")
		try form.prepend("<input id=first form=f>")
		let expected = ["before", "first", "inside", "after"]
		XCTAssertEqual(try controlIDs(document, "form"), expected)
		let clone = try XCTUnwrap(document.copy() as? Document)
		XCTAssertEqual(try controlIDs(clone, "form"), expected)
	}

	func testReplacingAFormDoesNotBindNewControlsToTheRemovedForm() throws {
		let document = try SwiftSoup.parse("<div id=host><form id=f></form></div>")
		let outgoing = try XCTUnwrap(document.getElementById("f") as? FormElement)
		let host = try XCTUnwrap(document.getElementById("host"))
		try host.html("<input id=new form=f>")
		XCTAssertNil(outgoing.parent())
		XCTAssertTrue(outgoing.elements().isEmpty())
		try host.append("<form id=f></form>")
		XCTAssertEqual(try controlIDs(document, "form"), ["new"])
	}

	func testFosteredFormKeepsItsTableControls() throws {
		let doc = try SwiftSoup.parse("<table><form id=f><tr><td><input id=x></td></tr></form></table>")
		XCTAssertEqual(try controlIDs(doc, "#f"), ["x"])
		let clone = try XCTUnwrap(doc.copy() as? Document)
		XCTAssertEqual(try controlIDs(clone, "#f"), ["x"])
	}

	func testRemovingExplicitOwnerAfterMoveUsesCurrentAncestor() throws {
		let doc = try SwiftSoup.parse("<form id=a><input id=x form=a></form><form id=b></form>")
		let input = try XCTUnwrap(doc.getElementById("x"))
		try doc.getElementById("b")?.appendChild(input)
		XCTAssertEqual(try controlIDs(doc, "#a"), ["x"])
		try input.removeAttr("form")
		XCTAssertEqual(try controlIDs(doc, "#a"), [])
		XCTAssertEqual(try controlIDs(doc, "#b"), ["x"])
	}

	func testAddingToResolvedControlListPreservesManualAssociations() throws {
		let doc = try SwiftSoup.parse("<input id=x form=f><form id=f><input id=y></form><input id=z>")
		let form = try XCTUnwrap(doc.getElementById("f") as? FormElement)
		let z = try XCTUnwrap(doc.getElementById("z"))
		form.elements().add(z)
		form.elements().add(0, z)
		XCTAssertEqual(try controlIDs(doc, "#f"), ["z", "x", "y", "z"])
		try doc.getElementById("y")?.attr("form", "elsewhere")
		XCTAssertEqual(try controlIDs(doc, "#f"), ["z", "x", "z"])
	}

	func testChangingFormAndIDAttributesUpdatesOwnership() throws {
		let document = try SwiftSoup.parse("<form id=a><input id=x></form><form id=b></form>")
		let control = try XCTUnwrap(document.getElementById("x"))
		let second = try XCTUnwrap(document.getElementById("b") as? FormElement)
		try control.attr("form", "b")
		XCTAssertEqual(try controlIDs(document, "#a"), [])
		XCTAssertEqual(second.elements().map { $0.id() }, ["x"])
		try second.attr("id", "c")
		XCTAssertTrue(second.elements().isEmpty())
		try control.removeAttr("form")
		XCTAssertEqual(try controlIDs(document, "#a"), ["x"])
	}

	func testManualAssociationsKeepOrderAndDuplicatesAlongsideExplicitControls() throws {
		let document = try SwiftSoup.parse("<input form=f id=x><form id=f></form><input id=y form=other><input id=z>")
		let form = try XCTUnwrap(document.select("form").first() as? FormElement)
		let y = try XCTUnwrap(document.getElementById("y"))
		let z = try XCTUnwrap(document.getElementById("z"))
		form.addElement(z).addElement(y).addElement(z)
		XCTAssertEqual(try controlIDs(document, "#f"), ["x", "z", "y", "z"])
		let clone = try XCTUnwrap(document.copy() as? Document)
		XCTAssertEqual(try controlIDs(clone, "#f"), ["x", "z", "y", "z"])
	}

	func testHasAssociatedControls() throws {
		//"button", "fieldset", "input", "keygen", "object", "output", "select", "textarea"
		let html = "<form id=1><button id=1><fieldset id=2 /><input id=3><keygen id=4><object id=5><output id=6>" +
		"<select id=7><option></select><textarea id=8><p id=9>"
		let doc: Document = try SwiftSoup.parse(html)

		let form: FormElement = try doc.select("form").first()! as! FormElement
		XCTAssertEqual(8, form.elements().size())
	}

	//todo:
//	func createsFormData() throws {
//		let html = "<form><input name='one' value='two'><select name='three'><option value='not'>" +
//			"<option value='four' selected><option value='five' selected><textarea name=six>seven</textarea>" +
//			"<input name='seven' type='radio' value='on' checked><input name='seven' type='radio' value='off'>" +
//			"<input name='eight' type='checkbox' checked><input name='nine' type='checkbox' value='unset'>" +
//			"<input name='ten' value='text' disabled>" +
//		"</form>";
//		let doc: Document = try Jsoup.parse(html);
//		let form: FormElement = try doc.select("form").first() as! FormElement
//		let data = form.formData();//List<Connection.KeyVal>
//		
//		XCTAssertEqual(6, data.size());
//		XCTAssertEqual("one=two", data.get(0).toString());
//		XCTAssertEqual("three=four", data.get(1).toString());
//		XCTAssertEqual("three=five", data.get(2).toString());
//		XCTAssertEqual("six=seven", data.get(3).toString());
//		XCTAssertEqual("seven=on", data.get(4).toString()); // set
//		XCTAssertEqual("eight=on", data.get(5).toString()); // default
//		// nine should not appear, not checked checkbox
//		// ten should not appear, disabled
//	}

	//todo:
//	@Test public void createsSubmitableConnection() {
//	String html = "<form action='/search'><input name='q'></form>";
//	Document doc = Jsoup.parse(html, "http://example.com/");
//	doc.select("[name=q]").attr("value", "jsoup");
//	
//	FormElement form = ((FormElement) doc.select("form").first());
//	Connection con = form.submit();
//	
//	assertEquals(Connection.Method.GET, con.request().method());
//	assertEquals("http://example.com/search", con.request().url().toExternalForm());
//	List<Connection.KeyVal> dataList = (List<Connection.KeyVal>) con.request().data();
//	assertEquals("q=jsoup", dataList.get(0).toString());
//	
//	doc.select("form").attr("method", "post");
//	Connection con2 = form.submit();
//	assertEquals(Connection.Method.POST, con2.request().method());
//	}

	//TODO:
//	func testActionWithNoValue() throws {
//	String html = "<form><input name='q'></form>";
//	Document doc = Jsoup.parse(html, "http://example.com/");
//	FormElement form = ((FormElement) doc.select("form").first());
//	Connection con = form.submit();
//	
//	assertEquals("http://example.com/", con.request().url().toExternalForm());
//	}

//TODO:
//	@Test public void actionWithNoBaseUri() {
//	String html = "<form><input name='q'></form>";
//	Document doc = Jsoup.parse(html);
//	FormElement form = ((FormElement) doc.select("form").first());
//	
//	
//	boolean threw = false;
//	try {
//	Connection con = form.submit();
//	} catch (IllegalArgumentException e) {
//	threw = true;
//	assertEquals("Could not determine a form action URL for submit. Ensure you set a base URI when parsing.",
//	e.getMessage());
//	}
//	assertTrue(threw);
//	}

	func testFormsAddedAfterParseAreFormElements() throws {
		let doc: Document = try SwiftSoup.parse("<body />")
		try doc.body()?.html("<form action='http://example.com/search'><input name='q' value='search'>")
		let formEl: Element = try doc.select("form").first()!
		XCTAssertNotNil(formEl as? FormElement)

		let form: FormElement =  formEl as! FormElement
		XCTAssertEqual(1, form.elements().size())
	}

	func testControlsAddedAfterParseAreLinkedWithForms() throws {
		let doc: Document = try SwiftSoup.parse("<body />")
		try doc.body()?.html("<form />")

		let formEl: Element = try doc.select("form").first()!
		try formEl.append("<input name=foo value=bar>")

		XCTAssertNotNil(formEl as? FormElement)
		let form: FormElement = formEl as! FormElement
		XCTAssertEqual(1, form.elements().size())

		//todo:
		///List<Connection.KeyVal> data = form.formData();
		//assertEquals("foo=bar", data.get(0).toString());
	}

	//todo:
//	func testUsesOnForCheckboxValueIfNoValueSet() throws {
//	let doc = try Jsoup.parse("<form><input type=checkbox checked name=foo></form>");
//	let form = try doc.select("form").first()! as! FormElement
//	List<Connection.KeyVal> data = form.formData();
//	assertEquals("on", data.get(0).value());
//	assertEquals("foo", data.get(0).key());
//	}

	//todo:
//	@Test public void adoptedFormsRetainInputs() {
//	// test for https://github.com/jhy/jsoup/issues/249
//	String html = "<html>\n" +
//	"<body>  \n" +
//	"  <table>\n" +
//	"      <form action=\"/hello.php\" method=\"post\">\n" +
//	"      <tr><td>User:</td><td> <input type=\"text\" name=\"user\" /></td></tr>\n" +
//	"      <tr><td>Password:</td><td> <input type=\"password\" name=\"pass\" /></td></tr>\n" +
//	"      <tr><td><input type=\"submit\" name=\"login\" value=\"login\" /></td></tr>\n" +
//	"   </form>\n" +
//	"  </table>\n" +
//	"</body>\n" +
//	"</html>";
//	Document doc = Jsoup.parse(html);
//	FormElement form = (FormElement) doc.select("form").first();
//	List<Connection.KeyVal> data = form.formData();
//	assertEquals(3, data.size());
//	assertEquals("user", data.get(0).key());
//	assertEquals("pass", data.get(1).key());
//	assertEquals("login", data.get(2).key());
//	}

	// Regression test for https://github.com/scinfu/SwiftSoup/issues/388
	func testFormChildInputsAreDirectChildren() throws {
		let html = """
			<html>
			<body>
			<form name="FORM0" method="post">
				<input type="hidden" name="a" value="1">
				<input type="hidden" name="b" value="2">
				<input type="hidden" name="c">
			</form>
			</body></html>
			"""
		let doc = try SwiftSoup.parse(html)

		// Input elements should be direct children of form
		let directInputs = try doc.select("form[name=FORM0] > input")
		XCTAssertEqual(3, directInputs.size(), "Expected 3 input elements as direct children of form")

		// Filtering for non-empty value should yield 2
		let inputsWithValue = try directInputs.filter { try !$0.attr("value").isEmpty }
		XCTAssertEqual(2, inputsWithValue.count, "Expected 2 input elements with non-empty value")
	}

	func testFormChildrenTreeStructure() throws {
		let html = "<form id='f'><div><input name='a'></div><input name='b'></form>"
		let doc = try SwiftSoup.parse(html)

		// input 'a' is inside a div, so not a direct child of form
		let directInputs = try doc.select("form#f > input")
		XCTAssertEqual(1, directInputs.size())
		XCTAssertEqual("b", try directInputs.first()!.attr("name"))

		// but descendant selector should find both
		let allInputs = try doc.select("form#f input")
		XCTAssertEqual(2, allInputs.size())
	}

	func testNestedFormElementsStructure() throws {
		let html = """
			<form name="test">
				<select name="sel"><option value="1">One</option></select>
				<textarea name="ta">text</textarea>
				<input name="in" value="val">
			</form>
			"""
		let doc = try SwiftSoup.parse(html)

		let form = try doc.select("form[name=test]").first()!
		// All form controls should be direct children (or descendants) of the form
		XCTAssertEqual(3, form.children().size(), "Form should have 3 direct child elements")
		XCTAssertEqual("select", form.children().first()!.tagName())
	}
}
