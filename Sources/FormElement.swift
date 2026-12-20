//
//  FormElement.swift
//  SwifSoup
//
//  Created by Nabil Chatbi on 29/09/16.
//

import Foundation

extension Element {
    // Programmatic form elements need not be FormElement instances.
    internal var isHTMLFormOrTemplate: Bool {
        namespace() == .html && (tagNameNormalUTF8() == UTF8Arrays.form || tagNameNormal() == "template")
    }
}

/**
 A HTML Form Element provides ready access to the form fields/controls that are associated with it. It also allows a
 form to easily be submitted.
 */
public class FormElement: Element {
    // The HTML table parser may associate controls outside the form's
    // subtree. Neither the control nor its old parent should be kept alive.
    private struct ParsedControl {
        weak var control: Element?
        weak var parent: Node?

        init(_ element: Element) {
            control = element
            parent = element.parentNode
        }

        var attached: Element? {
            guard let parent, let control, control.parentNode === parent else { return nil }
            return control
        }
    }
    private var parsedControls: [ParsedControl] = []
    private var manualControls: [(control: Element, index: Int?)] = []
    private weak var controlList: ControlList?

    // A resolved list can contain an ancestor (e.g. a fieldset). Let the
    // caller retain the snapshot and forward explicit additions to the form.
    private final class ControlList: Elements {
        weak var form: FormElement?

        override func add(_ element: Element) {
            super.add(element)
            form?.manualControls.append((element, nil))
        }

        override func add(_ index: Int, _ element: Element) {
            super.add(index, element)
            form?.manualControls.append((element, index))
        }
    }

    /**
     Create a new, standalone form element.
     
     - parameter tag:        tag of this element
     - parameter baseUri:    the base URI
     - parameter attributes: initial attributes
     - parameter skipChildReserve: Whether to skip reserving space for children in advance.
     */
    public override init(
        _ tag: Tag,
        _ baseUri: [UInt8],
        _ attributes: Attributes,
        skipChildReserve: Bool = false
    ) {
        super.init(tag, baseUri, attributes, skipChildReserve: skipChildReserve)
    }
    
    /**
     Create a new, standalone form element.
     
     - parameter tag:        tag of this element
     - parameter baseUri:    the base URI
     - parameter skipChildReserve: Whether to skip reserving space for children in advance.
     */
    public override init(
        _ tag: Tag,
        _ baseUri: [UInt8],
        skipChildReserve: Bool = false
    ) {
        super.init(tag, baseUri, skipChildReserve: skipChildReserve)
    }



    /**
     Get the list of form control elements associated with this form.
     - returns: form controls associated with this element.
     */
    public func elements() -> Elements {
        // Recompute implicit owners after moves, stopping at nested forms
        // and template boundaries. Traverse iteratively in document order.
        var controls: [Element] = []
        var pending = Array(childNodes.reversed())
        while let node = pending.popLast() {
            guard let child = node as? Element else { continue }
            if child.namespace() == .html {
                if child.isHTMLFormOrTemplate { continue }
                if child.tag().isFormListed(), !child.hasAttr(UTF8Arrays.form) {
                    controls.append(child)
                }
            }
            pending.append(contentsOf: child.childNodes.reversed())
        }

        var external = explicitlyOwnedControls()
        for association in parsedControls {
            guard let control = association.attached, !control.hasAttr(UTF8Arrays.form),
                  control.textMutationRoot() === textMutationRoot(),
                  !Self.hasFormOrTemplateAncestor(control) else { continue }
            external.append(control)
        }
        if !external.isEmpty {
            controls = inTreeOrder(controls + external)
        }
        for (control, index) in manualControls {
            controls.insert(control, at: min(index ?? controls.count, controls.count))
        }
        if let controlList {
            controlList.replaceContents(controls)
            return controlList
        }
        let result = ControlList(controls)
        result.form = self
        controlList = result
        return result
    }

    private static func hasFormOrTemplateAncestor(_ control: Element) -> Bool {
        var node = control.parentNode
        while let ancestor = node {
            if let element = ancestor as? Element, element.isHTMLFormOrTemplate { return true }
            node = ancestor.parentNode
        }
        return false
    }

    private func inTreeOrder(_ controls: [Element]) -> [Element] {
        // Merge controls from inside and outside the form in current tree order.
        let paths = controls.map { control -> (element: Element, path: [Int]) in
            var path: [Int] = []
            var node: Node? = control
            while let current = node {
                path.append(current.siblingIndex)
                node = current.parentNode
            }
            return (control, path)
        }
        let ordered = paths.sorted {
            $0.path.reversed().lexicographicallyPrecedes($1.path.reversed())
        }
        return ordered.map { $0.element }
    }

    // Resolve against the current tree so forward references, ID changes,
    // and DOM replacements work without retaining controls in other subtrees.
    private func explicitlyOwnedControls() -> [Element] {
        guard tagNameNormalUTF8() == UTF8Arrays.form, namespace() == .html,
              let id = attrSlice(UTF8Arrays.id), !id.isEmpty,
              let root = textMutationRoot() as? Element else { return [] }

        func outsideTemplate(_ element: Element) -> Bool {
            var ancestor = element.parent()
            while let parent = ancestor {
                if parent.namespace() == .html && parent.tagNameNormal() == "template" { return false }
                ancestor = parent.parent()
            }
            return true
        }

        // The first element with this exact ID must be this form. Attribute
        // value queries fold case and trim, so verify the original bytes too.
        guard root.getElementsById(id.toArray()).first(where: outsideTemplate) === self,
              let candidates = try? root.getElementsByAttributeValue("form", String(decoding: id, as: UTF8.self))
        else { return [] }
        return candidates.filter {
            $0.namespace() == .html && $0.tag().isFormListed()
                && $0.attrSlice(UTF8Arrays.form) == id && outsideTemplate($0)
        }
    }

    internal func addParsedControl(_ element: Element) {
        // Keep parser-only associations such as a form fostered out of a
        // table. Ordinary descendants derive their owner from the live tree.
        if !Self.hasFormOrTemplateAncestor(element) && !element.hasAttr(UTF8Arrays.form) {
            parsedControls.append(ParsedControl(element))
        }
    }

    /**
     Add a form control element to this form.
     - parameter element: form control to add
     - returns: this form element, for chaining
     */
    @discardableResult
    public func addElement(_ element: Element) -> FormElement {
        if let controlList {
            controlList.add(element)
        } else {
            manualControls.append((element, nil))
        }
        return self
    }

	//todo:
    /**
     * Prepare to submit this form. A Connection object is created with the request set up from the form values. You
     * can then set up other options (like user-agent, timeout, cookies), then execute it.
     * @return a connection prepared from the values of this form.
     * @throws IllegalArgumentException if the form's absolute action URL cannot be determined. Make sure you pass the
     * document's base URI when parsing.
     */
//    public func submit()throws->Connection {
//        let action: String = hasAttr("action") ? try absUrl("action") : try baseUri()
//        Validate.notEmpty(action, "Could not determine a form action URL for submit. Ensure you set a base URI when parsing.")
//        Connection.Method method = attr("method").toUpperCase().equals("POST") ?
//            Connection.Method.POST : Connection.Method.GET
//        
//        return Jsoup.connect(action)
//            .data(formData())
//            .method(method)
//    }

    //todo:
    /**
     * Get the data that this form submits. The returned list is a copy of the data, and changes to the contents of the
     * list will not be reflected in the DOM.
     * @return a list of key vals
     */
//    public List<Connection.KeyVal> formData() {
//        ArrayList<Connection.KeyVal> data = new ArrayList<Connection.KeyVal>();
//        
//        // iterate the form control elements and accumulate their values
//        for (Element el: elements) {
//            if (!el.tag().isFormSubmittable()) continue; // contents are form listable, superset of submitable
//            if (el.hasAttr("disabled")) continue; // skip disabled form inputs
//            String name = el.attr("name");
//            if (name.length() == 0) continue;
//            String type = el.attr("type");
//            
//            if ("select".equals(el.tagName())) {
//                Elements options = el.select("option[selected]");
//                boolean set = false;
//                for (Element option: options) {
//                    data.add(HttpConnection.KeyVal.create(name, option.val()));
//                    set = true;
//                }
//                if (!set) {
//                    Element option = el.select("option").first();
//                    if (option != null)
//                    data.add(HttpConnection.KeyVal.create(name, option.val()));
//                }
//            } else if ("checkbox".equalsIgnoreCase(type) || "radio".equalsIgnoreCase(type)) {
//                // only add checkbox or radio if they have the checked attribute
//                if (el.hasAttr("checked")) {
//                    final String val = el.val().length() >  0 ? el.val() : "on";
//                    data.add(HttpConnection.KeyVal.create(name, val));
//                }
//            } else {
//                data.add(HttpConnection.KeyVal.create(name, el.val()));
//            }
//        }
//        return data;
//    }

	public override func copy(with zone: NSZone? = nil) -> Any {
		let clone = FormElement(_tag, baseUri!, skipChildReserve: true)
		return copy(clone: clone)
	}

	public override func copy(parent: Node?) -> Node {
		let clone = FormElement(_tag, baseUri!, skipChildReserve: true)
		return copy(clone: clone, parent: parent)
	}

    override func copyForDeepClone(parent: Node?) -> Node {
        let clone = FormElement(_tag, baseUri!, skipChildReserve: true)
        return copy(
            clone: clone,
            parent: parent,
            copyChildren: false,
            rebuildIndexes: false,
            suppressQueryIndexDirty: true
        )
    }
    /// Resolve associations only after the whole structural clone exists. A
    /// control may precede its form, follow it, or occur outside its subtree.
    /// Trees without forms never allocate this mapping or perform this pass.
    internal static func rebindClonedControlAssociations(
        _ formCopies: [(FormElement, FormElement)],
        clonedParents: [(Node, Node)]
    ) {
        var associatedIDs: Set<ObjectIdentifier> = []
        for (original, _) in formCopies {
            for control in original.parsedControls.compactMap(\.attached) {
                associatedIDs.insert(ObjectIdentifier(control))
            }
            for (control, _) in original.manualControls {
                associatedIDs.insert(ObjectIdentifier(control))
            }
        }
        var controls: [ObjectIdentifier: Element] = [:]
        controls.reserveCapacity(associatedIDs.count)
        func record(_ original: Node, _ clone: Node) {
            let id = ObjectIdentifier(original)
            if associatedIDs.contains(id), let element = clone as? Element {
                controls[id] = element
            }
        }
        if !associatedIDs.isEmpty {
            // The clone queue retains each non-leaf parent and the root. Its
            // completed child arrays also provide every leaf's identity pair.
            for (original, clone) in clonedParents {
                record(original, clone)
                for (child, childClone) in zip(original.childNodes, clone.childNodes) {
                    record(child, childClone)
                }
            }
        }
        for (original, clone) in formCopies {
            // Preserve explicit order/duplicates and references outside the
            // copied tree; remap only controls that were structurally cloned.
            clone.parsedControls = original.parsedControls.compactMap { association in
                guard let control = association.attached,
                      let cloned = controls[ObjectIdentifier(control)] else { return nil }
                return ParsedControl(cloned)
            }
            clone.manualControls = original.manualControls.map { control, index in
                (controls[ObjectIdentifier(control)] ?? control, index)
            }
        }
    }

	public override func copy(clone: Node, parent: Node?) -> Node {
		let clone = clone as! FormElement
		clone.parsedControls = parsedControls
		clone.manualControls = manualControls
		return super.copy(clone: clone, parent: parent)
	}
}
