//
//  FormElement.swift
//  SwifSoup
//
//  Created by Nabil Chatbi on 29/09/16.
//

import Foundation

/**
 A HTML Form Element provides ready access to the form fields/controls that are associated with it. It also allows a
 form to easily be submitted.
 */
public class FormElement: Element {
    private var _elements: Elements = Elements()
    private var manualIndices: Set<Int> = []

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
        // Keep parser associations (including fostered controls) as the
        // fallback when a form attribute is removed. Manual additions are
        // independent of markup and may intentionally contain duplicates.
        let explicit = explicitlyOwnedControls()
        let associated = _elements.array()
        if explicit.isEmpty && !associated.contains(where: { $0.hasAttr(UTF8Arrays.form) }) {
            return _elements
        }

        var controls = explicit
        var manual: [Element] = []
        for (index, control) in associated.enumerated() {
            if manualIndices.contains(index) {
                manual.append(control)
            } else if !control.hasAttr(UTF8Arrays.form) {
                controls.append(control)
            }
        }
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
        return Elements(ordered.map { $0.element } + manual)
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
        _elements.add(element)
    }

    /**
     Add a form control element to this form.
     - parameter element: form control to add
     - returns: this form element, for chaining
     */
    @discardableResult
    public func addElement(_ element: Element) -> FormElement {
        manualIndices.insert(_elements.size())
        _elements.add(element)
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
            for control in original._elements.array() {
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
            clone.manualIndices = original.manualIndices
            clone._elements = Elements(original._elements.array().map {
                controls[ObjectIdentifier($0)] ?? $0
            })
        }
    }

	public override func copy(clone: Node, parent: Node?) -> Node {
		let clone = clone as! FormElement
		clone.manualIndices = manualIndices
		for att in _elements.array() {
			clone._elements.add(att)
		}
		return super.copy(clone: clone, parent: parent)
	}
}
