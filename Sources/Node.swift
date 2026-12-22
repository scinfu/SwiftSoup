//
//  Node.swift
//  SwifSoup
//
//  Created by Nabil Chatbi on 29/09/16.
//

import Foundation

fileprivate let childNodesDiffAlgorithmThreshold: Int = 10

@usableFromInline
internal final class Weak<T: AnyObject> {
    @usableFromInline
    weak var value: T?
    
    @usableFromInline
    init(_ value: T) {
        self.value = value
    }
}

open class Node: Equatable, Hashable {
    @usableFromInline
    var baseUri: [UInt8]?
    @usableFromInline
    var attributes: Attributes? {
        didSet {
            if oldValue !== attributes {
                oldValue?.removeOwner(self)
                attributes?.addOwner(self)
            }
        }
    }

    @inline(__always)
    internal func ensureAttributesForWrite() -> Attributes {
        if let attributes {
            return attributes
        }
        let created = Attributes()
        attributes = created
        return created
    }
    
    @usableFromInline
    internal var sourceRange: SourceRange? = nil
    
    @usableFromInline
    internal var sourceRangeIsComplete: Bool = false
    
    @usableFromInline
    internal var sourceRangeDirty: Bool = false

    internal var hasExplicitBaseUri = false
    
    @usableFromInline
    internal var sourceBuffer: SourceBuffer? = nil
    
    @usableFromInline
    internal unowned(unsafe) var _parentNode: Node? = nil

    /// Weak fallback used only when a node has a parent pointer without being
    /// owned in `parent.childNodes` (e.g. `copy(parent:)` or standalone `setParentNode`).
    @usableFromInline
    internal weak var _detachedParentNode: Node? = nil

    @usableFromInline
    var parentNode: Node? {
        @inline(__always)
        get { _parentNode ?? _detachedParentNode }
        @inline(__always)
        set {
            let oldValue = _parentNode ?? _detachedParentNode
            _parentNode = nil
            _detachedParentNode = newValue
            guard let element = self as? Element, oldValue !== newValue else { return }
            if element.suppressQueryIndexDirty {
                return
            }
            if element.isInBulkBuild() {
                return
            }
            element.markQueryIndexesDirty()
        }
    }

    /// Sets parent for a node that is owned by `parent.childNodes` (guaranteed to be
    /// cleared on `removeChild`/`replaceChild`/`tearDownChildNodesIteratively`).
    @inline(__always)
    @usableFromInline
    internal func setOwnedParentNode(_ parent: Node) {
        let oldValue = _parentNode ?? _detachedParentNode
        _detachedParentNode = nil
        _parentNode = parent
        guard let element = self as? Element, oldValue !== parent else { return }
        if element.suppressQueryIndexDirty {
            return
        }
        if element.isInBulkBuild() {
            return
        }
        // Appending an ordinary leaf cannot change which base wins. Avoid a
        // document-wide lookup on every iteration of an appendElement loop.
        element.markQueryIndexesDirty(mayChangeBase: element.mayContainHTMLBase)
    }

    /// Fast bulk-build parent assignment that avoids `didSet` invalidation overhead.
    /// Caller must ensure `parent.childNodes` owns `self`.
    @inline(__always)
    @usableFromInline
    internal func setParentNodeBulk(_ parent: Node) {
        _detachedParentNode = nil
        _parentNode = parent
    }

    @inline(__always)
    @usableFromInline
    internal func isInBulkBuild() -> Bool {
        var current: Node = self
        while let parent = current._parentNode ?? current._detachedParentNode {
            current = parent
        }
        return (current as? Document)?.isBulkBuilding == true
    }
    
    /// Text cache versioning for the root of a tree (Document or standalone root Element).
    @usableFromInline
    internal var textMutationVersion: Int = 0
    
    @usableFromInline
    var childNodes: [Node]
    
    /**
     Get the list index of this node in its node sibling list. I.e. if this is the first node
     sibling, returns 0.
     - returns: position in node sibling list
     - seealso: ``Element/elementSiblingIndex()``
     */
    public private(set) var siblingIndex: Int = 0
    
    private static let abs = "abs:".utf8Array
    private static let absCount = abs.count
    fileprivate static let empty = "".utf8Array
    
    @inline(__always)
    private static func hasAbsPrefix(_ key: [UInt8]) -> Bool {
        if key.count < absCount { return false }
        for i in 0..<absCount {
            let b = key[i]
            let lower = (b >= 65 && b <= 90) ? b + 32 : b
            if lower != abs[i] {
                return false
            }
        }
        return true
    }
    
    /**
     Create a new Node.
     - parameter baseUri: base URI
     - parameter attributes: attributes (not `nil`, but may be empty)
     - parameter skipChildReserve: Whether to skip reserving space for children in advance.
     */
    public init(
        _ baseUri: [UInt8],
        _ attributes: Attributes,
        skipChildReserve: Bool = false
    ) {
        self.childNodes = []
        if !skipChildReserve && self is Element || self is DocumentType {
            childNodes.reserveCapacity(32)
        }
        self.baseUri = baseUri.isEmpty ? baseUri : baseUri.trim()
        self.attributes = attributes
        attributes.addOwner(self)
    }

    public init(
        _ baseUri: [UInt8],
        attributes: Attributes?,
        skipChildReserve: Bool = false
    ) {
        childNodes = []
        if !skipChildReserve && self is Element || self is DocumentType {
            childNodes.reserveCapacity(32)
        }
        self.baseUri = baseUri.isEmpty ? baseUri : baseUri.trim()
        self.attributes = attributes
        attributes?.addOwner(self)
    }
    
    public init(
        _ baseUri: [UInt8],
        skipChildReserve: Bool = false
    ) {
        childNodes = []
        if !skipChildReserve && self is Element || self is DocumentType {
            childNodes.reserveCapacity(32)
        }
        self.baseUri = baseUri.isEmpty ? baseUri : baseUri.trim()
        self.attributes = nil
    }
    
    /**
     Default constructor. Doesn't setup base uri, children, or attributes; use with caution.
     */
    public init(
        skipChildReserve: Bool = false
    ) {
        self.childNodes = []
        if !skipChildReserve && self is Element || self is DocumentType {
            childNodes.reserveCapacity(32)
        }
        
        self.attributes = nil
        self.baseUri = nil
    }

    deinit {
        // `childNodes` holds strong references, so the default release chain
        // (Node.deinit -> release childNodes -> child Node.deinit -> ...) recurses
        // once per nesting level. Deeply nested HTML overflows small thread stacks,
        // so unwind the subtree iteratively instead.
        tearDownChildNodesIteratively()
    }

    /// Releases the descendant subtree without recursing through `deinit`.
    ///
    /// Children are drained onto a work stack; a popped node held only by the
    /// stack (`isKnownUniquelyReferenced`) is about to deinit, so its own
    /// children are hoisted onto the stack and its `childNodes` cleared before
    /// it is dropped - it then deinits with an empty `childNodes` and the chain
    /// never nests. Nodes still referenced elsewhere are left fully intact, so
    /// this is behaviourally identical to the default recursive release.
    private func tearDownChildNodesIteratively() {
        attributes?.removeOwner(self)
        (self as? Element)?.selectorResultCache = nil
        if childNodes.isEmpty { return }
        let docSourceBuffer = (self is Document) ? self.sourceBuffer : nil
        var stack = childNodes
        childNodes.removeAll(keepingCapacity: false)
        for child in stack {
            if child._parentNode === self {
                child._parentNode = nil
            }
        }
        while !stack.isEmpty {
            var node = stack.removeLast()
            if isKnownUniquelyReferenced(&node) {
                node.attributes?.removeOwner(node)
                (node as? Element)?.selectorResultCache = nil
                if !node.childNodes.isEmpty {
                    for child in node.childNodes {
                        if child._parentNode === node {
                            child._parentNode = nil
                        }
                    }
                    stack.append(contentsOf: node.childNodes)
                    node.childNodes.removeAll(keepingCapacity: false)
                }
            } else if let docSourceBuffer {
                node.preserveSourceBuffer(docSourceBuffer)
            }
            // `node` leaves scope here: if it was uniquely held it deinits now,
            // with an already-empty `childNodes`, so no recursion occurs.
        }
    }

    /**
     Get the node name of this node. Use for debugging purposes and not logic switching (for that, use instanceof).
     - returns: node name
     */
    public func nodeName() -> String {
        preconditionFailure("This method must be overridden")
    }
    
    public func nodeNameUTF8() -> [UInt8] {
        preconditionFailure("This method must be overridden")
    }
    
    /**
     Get an attribute's value by its key. **Case insensitive.**
     
     To get an absolute URL from an attribute that may be relative to the element's base URI, prefix the key with `abs`,
     which is a shortcut to the ``absUrl(_:)-(String)`` method.
     
     E.g.:
     ```swift
     let urlString = a.attr("abs:href")
     ```
     
     - parameter attributeKey: The attribute key.
     - returns: The attribute, or empty string if not present (to avoid `nil`s).
     - seealso: ``getAttributes()``, ``hasAttr(_:)-(String)``, ``absUrl(_:)-(String)``
     */
    open func attr(_ attributeKey: [UInt8]) throws -> [UInt8] {
        guard let attributes = attributes else {
            if Node.hasAbsPrefix(attributeKey) {
                return try absUrl(attributeKey.substring(Node.abs.count))
            }
            return Node.empty
        }
        let valSlice = try attributes.getIgnoreCaseSlice(key: attributeKey)
        if !valSlice.isEmpty {
            return valSlice.toArray()
        } else if Node.hasAbsPrefix(attributeKey) {
            return try absUrl(attributeKey.substring(Node.abs.count))
        } else {
            return Node.empty
        }
    }
    
    open func attr(_ attributeKey: String) throws -> String {
        return try String(decoding: attr(attributeKey.utf8Array), as: UTF8.self)
    }
    
    /**
     Get all of the element's attributes.
     - returns: attributes (which implements iterable, in same order as presented in original HTML).
     */
    open func getAttributes() -> Attributes? {
        return attributes
    }
    
    /**
     Set an attribute (key=value). If the attribute already exists, it is replaced.
     - parameter attributeKey: The attribute key.
     - parameter attributeValue: The attribute value.
     - returns: this (for chaining)
     */
    @discardableResult
    open func attr(_ attributeKey: [UInt8], _ attributeValue: [UInt8]) throws -> Node {
        try ensureAttributesForWrite().put(attributeKey, attributeValue)
        markSourceDirty()
        return self
    }
    
    @discardableResult
    open func attr(_ attributeKey: String, _ attributeValue: String) throws -> Node {
        if let lookup = UTF8Arrays.attributeLookup[attributeKey] {
            try ensureAttributesForWrite().put(lookup, attributeValue.utf8Array)
            markSourceDirty()
            return self
        }
        try ensureAttributesForWrite().put(attributeKey, attributeValue)
        markSourceDirty()
        return self
    }
    
    /**
     Test if this element has an attribute. **Case insensitive.**
     - parameter attributeKey: The attribute key to check.
     - returns: true if the attribute exists, false if not.
     */
    open func hasAttr(_ attributeKey: String) -> Bool {
        if let lookup = UTF8Arrays.attributeLookup[attributeKey] {
            return hasAttr(lookup)
        }
        return hasAttr(attributeKey.utf8Array)
    }
    
    /**
     Test if this element has an attribute. **Case insensitive.**
     - parameter attributeKey: The attribute key to check.
     - returns: true if the attribute exists, false if not.
     */
    open func hasAttr(_ attributeKey: [UInt8]) -> Bool {
        guard let attributes = attributes else {
            return false
        }
        if Node.hasAbsPrefix(attributeKey) {
            let key = ArraySlice(attributeKey.dropFirst(Node.absCount))
            do {
                let abs = try absUrl(key)
                if (attributes.hasKeyIgnoreCase(key: key) && !abs.isEmpty) {
                    return true
                }
            } catch {
                // Invalid virtual suffixes must not hide a physical attribute
                // with the complete name (for example a literal "abs:").
            }
            
        }
        return attributes.hasKeyIgnoreCase(key: attributeKey)
    }

    
    /**
     Remove an attribute from this element.
     - parameter attributeKey: The attribute to remove.
     - returns: this node, for chaining
     */
    @discardableResult
    open func removeAttr(_ attributeKey: [UInt8]) throws -> Node {
        try attributes?.removeIgnoreCase(key: attributeKey)
        markSourceDirty()
        return self
    }
    
    @discardableResult
    open func removeAttr(_ attributeKey: String) throws -> Node {
        if let lookup = UTF8Arrays.attributeLookup[attributeKey] {
            return try removeAttr(lookup)
        }
        return try removeAttr(attributeKey.utf8Array)
    }
    
    /**
     Get the base URI of this node.
     - returns: base URI
     */
    open func getBaseUri() -> String {
        return String(decoding: getBaseUriUTF8(), as: UTF8.self)
    }
    
    open func getBaseUriUTF8() -> [UInt8] {
        physicalOwnerDocument()?.refreshHTMLBaseIfNeeded()
        return baseUri ?? []
    }
    
    /**
     Update the base URI of this node and all of its descendants.
     - parameter baseUri: base URI to set
     */
    open func setBaseUri(_ baseUri: String) throws {
        try setBaseUri(baseUri.utf8Array)
    }
    
    open func setBaseUri(_ baseUri: [UInt8]) throws {
        class nodeVisitor: NodeVisitor {
            private let baseUri: [UInt8]
            init(_ baseUri: [UInt8]) {
                self.baseUri = baseUri
            }
            
            func head(_ node: Node, _ depth: Int) throws {
                node.baseUri = baseUri
                node.hasExplicitBaseUri = true
                (node as? Element)?.invalidateSelectorResultCache()
            }
            
            func tail(_ node: Node, _ depth: Int) throws {
            }
        }
        // Resolved-URL selectors may be cached on any subtree or ancestor.
        // Physical attribute indexes and text caches do not depend on base URI.
        var ancestor = parentNode
        while let node = ancestor {
            (node as? Element)?.invalidateSelectorResultCache()
            ancestor = node.parentNode
        }
        try traverse(nodeVisitor(baseUri))
    }
    
    /**
     Get an absolute URL from a URL attribute that may be relative (i.e. an `<a href>` or
     `<img src>`).
     
     E.g.:
     ```swift
     let absUrlString = linkEl.absUrl("href")
     ```
     
     If the attribute value is already absolute (i.e. it starts with a protocol, like
     `http://` or `https://` etc), and it successfully parses as a URL, the attribute is
     returned directly. Otherwise, it is treated as a URL relative to the element's ``Node/getBaseUri()``, and made
     absolute using that.
     
     As an alternate, you can use the ``attr(_:)-(String)`` method with the `abs:` prefix, e.g.:
     ```swift
     let absUrlString = linkEl.attr("abs:href")
     ```
     
     - parameter attributeKey: The attribute key
     - returns: An absolute URL if one could be made, or an empty string if the attribute was missing or
     could not be made successfully into a URL.
     - seealso: ``attr(_:)-(String)``
     */
    open func absUrl(_ attributeKey: String) throws -> String {
        return try String(decoding: absUrl(attributeKey.utf8Array), as: UTF8.self)
    }
    
    open func absUrl<T: Collection>(_ attributeKey: T) throws -> [UInt8] where T.Element == UInt8 {
        try Validate.notEmpty(string: attributeKey)
        
        let keyStr = String(decoding: attributeKey, as: UTF8.self)
        if (!hasAttr(keyStr)) {
            return Node.empty // nothing to make absolute with
        } else {
            let relUrl = StringUtil.strippingIgnoredURLCharacters(try attr(keyStr))
            return StringUtil.resolve(String(decoding: getBaseUriUTF8(), as: UTF8.self), relUrl: relUrl).utf8Array
        }
    }
    
    /**
     Get a child node by its 0-based index.
     - parameter index: index of child node
     - warning: Crashes if the index is out of bounds!
     - returns: the child node at this index.
     */
    @inline(__always)
    open func childNode(_ index: Int) -> Node {
        return childNodes[index]
    }
    
    /**
     Get this node's children. Presented as an unmodifiable list: new children can not be added, but the child nodes
     themselves can be manipulated.
     - returns: list of children. If no children, returns an empty list.
     */
    @inline(__always)
    open func getChildNodes() -> Array<Node> {
        return childNodes
    }
    
    /**
     Returns a deep copy of this node's children. Changes made to these nodes will not be reflected in the original
     nodes
     - returns: a deep copy of this node's children
     */
    @inline(__always)
    open func childNodesCopy() -> Array<Node> {
        return childNodes.map { $0.copy() as! Node }
    }
    
    /**
     Get the number of child nodes that this node holds.
     - returns: the number of child nodes that this node holds.
     */
    @inline(__always)
    public func childNodeSize() -> Int {
        return childNodes.count
    }
    
    @inline(__always)
    public func hasChildNodes() -> Bool {
        return !childNodes.isEmpty
    }
    
    @inline(__always)
    final func childNodesAsArray() -> [Node] {
        return childNodes as Array
    }
    
    /**
     Gets this node's parent node.
     - returns: parent node or `nil` if no parent.
     */
    @inline(__always)
    open func parent() -> Node? {
        return parentNode
    }
    
    /**
     Gets this node's parent node. Node overridable by extending classes, so useful if you really just need the Node type.
     - returns: parent node or `nil` if no parent.
     */
    @inline(__always)
    final func getParentNode() -> Node? {
        return parentNode
    }
    
    /**
     Gets the Document associated with this Node.
     - returns: the Document associated with this Node, or `nil` if there is no such Document.

     Lookup is iterative for built-in node types. Application-defined subclasses
     remain open dispatch points so overrides on ancestors are honored; chains of
     application-defined subclasses can still recurse through inherited base calls.
     */
    @inline(__always)
    open func ownerDocument() -> Document? {
        if let document = self as? Document {
            return document
        }
        var current: Node = self
        while let parent = current.parentNode {
            let parentType = type(of: parent)
            if parentType == Document.self {
                return parent as? Document
            }
            // These are all built-in Node subclasses in the library. Dispatch on
            // application subclasses so an ancestor override can redirect lookup.
            if parentType != Element.self,
               parentType != Node.self,
               parentType != FormElement.self,
               parentType != TextNode.self,
               parentType != DataNode.self,
               parentType != Comment.self,
               parentType != DocumentType.self,
               parentType != XmlDeclaration.self {
                return parent.ownerDocument()
            }
            current = parent
        }
        return current as? Document
    }

    /// A token that changes when text content in this node's tree mutates.
    /// Use this to invalidate external caches that depend on text content.
    @inline(__always)
    public func textMutationVersionToken() -> Int {
        var node: Node = self
        while let parent = node.parentNode {
            node = parent
        }
        return node.textMutationVersion
    }
    
    /**
     Remove (delete) this node from the DOM tree. If this node has children, they are also removed.
     */
    @inline(__always)
    open func remove() throws {
        try parentNode?.removeChild(self)
    }
    
    @inline(__always)
    @usableFromInline
    internal func textMutationRoot() -> Node {
        var node: Node = self
        while let parent = node.parentNode {
            node = parent
        }
        return node
    }
    
    @inline(__always)
    @usableFromInline
    internal func bumpTextMutationVersion() {
        let root = textMutationRoot()
        root.textMutationVersion &+= 1
    }

    @inline(__always)
    @usableFromInline
    internal func markSourceDirty(force: Bool = false) {
        markSourceDirty(force: force, registerDirtyRoot: true)
    }

    @inline(__always)
    @usableFromInline
    internal func markSourceDirty(force: Bool = false, registerDirtyRoot: Bool) {
        if !force, isInBulkBuild() {
            return
        }
        var node: Node? = self
        var shouldRegisterDirtyRoot = registerDirtyRoot
        while let current = node {
            if current.sourceRangeDirty {
                if shouldRegisterDirtyRoot {
                    current.ownerDocument()?.registerDirtySourceRoot(current)
                    shouldRegisterDirtyRoot = false
                }
                // Parser-synthesized nodes (e.g. an implied tbody) can be dirty
                // beneath clean, source-ranged ancestors. Mutations must keep
                // walking so those ancestors cannot replay stale source bytes.
                if force {
                    return
                }
                node = current.parentNode
                continue
            }
            current.sourceRangeDirty = true
            if shouldRegisterDirtyRoot {
                current.ownerDocument()?.registerDirtySourceRoot(current)
                shouldRegisterDirtyRoot = false
            }
            node = current.parentNode
        }
    }

    @inline(__always)
    @usableFromInline
    internal func setSourceRange(_ range: SourceRange, complete: Bool) {
        sourceRange = range
        sourceRangeIsComplete = complete
        sourceRangeDirty = false
    }

    @inline(__always)
    @usableFromInline
    internal func setSourceRangeEnd(_ end: Int) {
        guard var range = sourceRange, end >= range.end else { return }
        range.end = end
        sourceRange = range
        sourceRangeIsComplete = true
        sourceRangeDirty = false
    }

    @inline(__always)
    @usableFromInline
    internal func isAncestor(of node: Node) -> Bool {
        var current = node.parentNode
        while let candidate = current {
            if candidate === self {
                return true
            }
            current = candidate.parentNode
        }
        return false
    }
    
    /**
     Insert the specified HTML into the DOM before this node (i.e. as a preceding sibling).
     - parameter html: HTML to add before this node
     - returns: this node, for chaining
     - seealso: ``after(_:)-(String)``
     */
    @discardableResult
    @inline(__always)
    open func before(_ html: String) throws -> Node {
        try addSiblingHtml(siblingPosition(), html)
        return self
    }
    
    /**
     Insert the specified HTML into the DOM before this node (i.e. as a preceding sibling).
     - parameter html: HTML to add before this node
     - returns: this node, for chaining
     - seealso: ``after(_:)-(String)``
     */
    @discardableResult
    @inline(__always)
    open func before(_ html: [UInt8]) throws -> Node {
        try addSiblingHtml(siblingPosition(), html)
        return self
    }
    
    /**
     Insert the specified node into the DOM before this node (i.e. as a preceding sibling).
     - parameter node: to add before this node
     - returns: this node, for chaining
     - seealso: ``after(_:)-(Node)``
     */
    @discardableResult
    @inline(__always)
    open func before(_ node: Node) throws -> Node {
        try Validate.notNull(obj: node)
        let index = try siblingPosition()
        try parentNode?.addChildren(index, node)
        return self
    }
    
    /**
     Insert the specified HTML into the DOM after this node (i.e. as a following sibling).
     - parameter html: HTML to add after this node
     - returns: this node, for chaining
     - seealso: ``before(_:)-(String)``
     */
    @discardableResult
    @inline(__always)
    open func after(_ html: String) throws -> Node {
        try addSiblingHtml(siblingPosition() + 1, html)
        return self
    }
    
    /**
     Insert the specified node into the DOM after this node (i.e. as a following sibling).
     - parameter node: to add after this node
     - returns: this node, for chaining
     - seealso: ``before(_:)-(Node)``
     */
    @discardableResult
    @inline(__always)
    open func after(_ node: Node) throws -> Node {
        try Validate.notNull(obj: node)
        let index = try siblingPosition()
        try parentNode?.addChildren(index + 1, node)
        return self
    }
    
    private func addSiblingHtml(_ index: Int, _ html: String) throws {
        try addSiblingHtml(index, html.utf8Array)
    }
    
    private func addSiblingHtml(_ index: Int, _ html: [UInt8]) throws {
        try Validate.notNull(obj: parentNode)
        
        let context: Element? = parent() as? Element
        
        let nodes: Array<Node> = try Parser.parseMutationFragment(html, context, context?.getBaseUriUTF8() ?? getBaseUriUTF8())
        try parentNode?.addChildren(index, nodes)
    }
    
    /**
     Insert the specified HTML into the DOM after this node (i.e. as a following sibling).
     - parameter html: HTML to add after this node
     - returns: this node, for chaining
     - seealso: ``before(_:)-(String)``
     */
    @discardableResult
    @inline(__always)
    open func after(html: String) throws -> Node {
        try addSiblingHtml(siblingPosition() + 1, html)
        return self
    }
    
    /**
     Insert the specified node into the DOM after this node (i.e. as a following sibling).
     - parameter node: to add after this node
     - returns: this node, for chaining
     - seealso: ``before(_:)-(Node)``
     */
    @discardableResult
    @inline(__always)
    open func after(node: Node) throws -> Node {
        try Validate.notNull(obj: node)
        let index = try siblingPosition()
        try parentNode?.addChildren(index + 1, node)
        return self
    }
    
    @inline(__always)
    open func addSiblingHtml(index: Int, _ html: String)throws {
        _ = try siblingPosition()
        try addSiblingHtml(index, html)
    }
    
    /**
     Wrap the supplied HTML around this node.
     - parameter html: HTML to wrap around this node, e.g. `<div class="head"></div>`. The parsed fragment is subject to the parser's nesting limits.
     - returns: this node, for chaining.
     */
    @discardableResult
    open func wrap(_ html: String) throws -> Node? {
        try Validate.notEmpty(string: html.utf8Array)
        
        let context: Element? = parent() as? Element
        var wrapChildren: Array<Node> = try Parser.parseMutationFragment(html.utf8Array, context, getBaseUriUTF8())
        let wrapNode: Node? = !wrapChildren.isEmpty ? wrapChildren[0] : nil
        if (wrapNode == nil || !(((wrapNode as? Element) != nil))) { // nothing to wrap with; noop
            return nil
        }
        
        let wrap: Element = wrapNode as! Element
        let deepest: Element = getDeepChild(el: wrap)
        try parentNode?.replaceChild(self, wrap)
        wrapChildren = wrapChildren.filter { $0 != wrap}
        try deepest.addChildren(self)
        
        // remainder (unbalanced wrap, like <div></div><p></p> -- The <p> is remainder)
        if !wrapChildren.isEmpty {
            try wrap.addChildren(wrapChildren)
        }
        return self
    }
    
    /**
     Removes this node from the DOM, and moves its children up into the node's parent. This has the effect of dropping
     the node but keeping its children.
     
     For example, with the input HTML:
     ```html
     <div>One <span>Two <b>Three</b></span></div>
     ```
     
     Calling `element.unwrap()` on the `span` element will result in the HTML:
     ```html
     <div>One Two <b>Three</b></div>
     ```
     
     and the `"Two "` ``TextNode`` being returned.
     
     - returns: the first child of this node, after the node has been unwrapped. `nil` if the node had no children.
     - seealso: ``remove()``, ``wrap(_:)``
     */
    @discardableResult
    open func unwrap() throws ->Node? {
        let index = try siblingPosition()
        
        let firstChild: Node? = !childNodes.isEmpty ? childNodes[0] : nil
        try parentNode?.addChildren(index, self.childNodesAsArray())
        try self.remove()
        
        return firstChild
    }
    
    @inline(__always)
    private func getDeepChild(el: Element) -> Element {
        var current = el
        while let first = current.childNodes.first(where: { $0 is Element }) as? Element {
            current = first
        }
        return current
    }
    
    /**
     Replace this node in the DOM with the supplied node.
     - parameter input: the node that will will replace the existing node.
     */
    @inlinable
    public func replaceWith(_ input: Node) throws {
        try Validate.notNull(obj: input)
        try Validate.notNull(obj: parentNode)
        try parentNode?.replaceChild(self, input)
    }
    
    @inline(__always)
    @usableFromInline
    internal func preserveSourceBuffer(_ sourceBuffer: SourceBuffer) {
        var stack: [Node] = [self]
        while let current = stack.popLast() {
            if current.sourceBuffer == nil, current.sourceRange != nil {
                current.sourceBuffer = sourceBuffer
            }
            if !current.childNodes.isEmpty {
                stack.append(contentsOf: current.childNodes)
            }
        }
    }

    @inline(__always)
    @usableFromInline
    internal func physicalOwnerDocument() -> Document? {
        var current: Node? = self
        while let node = current {
            if let doc = node as? Document {
                return doc
            }
            current = node._parentNode ?? node._detachedParentNode
        }
        return nil
    }

    @inline(__always)
    @usableFromInline
    internal func documentBeforeDetachment() -> Document? {
        let document = physicalOwnerDocument()
        // Once detached, retained nodes can only use their stored URL.
        document?.refreshHTMLBaseIfNeeded()
        return document
    }

    @inline(__always)
    @usableFromInline
    internal func preserveSourceBufferBeforeDetachment(from parent: Node) {
        guard let oldSourceBuffer = parent.documentBeforeDetachment()?.sourceBuffer else {
            return
        }
        preserveSourceBuffer(oldSourceBuffer)
    }

    @inline(__always)
    @usableFromInline
    internal func preserveSourceBufferAcrossDocumentAdoption(to newParent: Node) {
        guard let oldDoc = documentBeforeDetachment(),
              let oldSourceBuffer = oldDoc.sourceBuffer else {
            return
        }
        if let newDoc = newParent.physicalOwnerDocument(), oldDoc === newDoc {
            return
        }
        preserveSourceBuffer(oldSourceBuffer)
    }

    @inline(__always)
    public func setParentNode(_ parentNode: Node) throws {
        try parentNode.validateChildInsertion(self)
        if let oldParent = self.parentNode {
            preserveSourceBufferAcrossDocumentAdoption(to: parentNode)
            try oldParent.removeChild(self, preserveSourceBufferOnDetachment: false)
        }
        self.parentNode = parentNode
    }
    
    // setParentNode and copy(parent:) can establish a weak backlink without
    // inserting the node. The public sibling index can also be stale.
    @usableFromInline
    internal func indexOfChild(_ child: Node) -> Int? {
        let index = child.siblingIndex
        if childNodes.indices.contains(index), childNodes[index] === child {
            return index
        }
        return childNodes.firstIndex { $0 === child }
    }

    private func siblingPosition() throws -> Int {
        guard let index = parentNode?.indexOfChild(self) else {
            throw Exception.Error(type: .IllegalArgumentException, Message: "Node must be a child of its parent")
        }
        return index
    }

    @inlinable
    public func replaceChild(_ out: Node, _ input: Node) throws {
        // Validate the target before detaching the replacement from its tree.
        try Validate.isTrue(val: out.parentNode === self && indexOfChild(out) != nil)
        try Validate.notNull(obj: input)
        guard out !== input else { return }
        try validateChildInsertion(input)
        if let inputParent = input.parentNode {
            input.preserveSourceBufferAcrossDocumentAdoption(to: self)
            try inputParent.removeChild(input, preserveSourceBufferOnDetachment: false)
        }
        out.preserveSourceBufferBeforeDetachment(from: self)
        
        // Removing an earlier sibling may have shifted the target.
        guard let index = indexOfChild(out) else {
            throw Exception.Error(type: .IllegalArgumentException, Message: "Replacement target is no longer a child")
        }
        input.inheritHTMLBase(from: self)
        childNodes[index] = input
        input.setOwnedParentNode(self)
        input.setSiblingIndex(index)
        out.parentNode = nil
        markSourceDirty()
        out.markSourceDirty()
        input.markSourceDirty()
        if (out is Element) || (input is Element), let element = self as? Element {
            element.markQueryIndexesDirty()
        }
        bumpTextMutationVersion()
    }
    
    @inlinable
    public func removeChild(_ out: Node) throws {
        try removeChild(out, preserveSourceBufferOnDetachment: true)
    }

    @usableFromInline
    internal func removeChild(_ out: Node, preserveSourceBufferOnDetachment: Bool) throws {
        try Validate.isTrue(val: out.parentNode === self)
        if preserveSourceBufferOnDetachment {
            out.preserveSourceBufferBeforeDetachment(from: self)
        }
        guard let index = indexOfChild(out) else {
            out.parentNode = nil
            return
        }
        childNodes.remove(at: index)
        reindexChildren(index)
        out.parentNode = nil
        markSourceDirty()
        if let removed = out as? Element, let element = self as? Element {
            element.markQueryIndexesDirty(mayChangeBase: removed.mayContainHTMLBase)
        }
        bumpTextMutationVersion()
    }
    
    @inline(__always)
    public func addChildren(_ children: Node...) throws {
        //most used. short circuit addChildren(int), which hits reindex children and array copy
        try addChildren(children)
    }
    
    @inline(__always)
    private static func isBuiltInMutationContainer(_ node: Node) -> Bool {
        let concreteType = type(of: node)
        return concreteType == Element.self || concreteType == FormElement.self || concreteType == Document.self
    }

    @inline(__always)
    internal static func isBuiltInMutationNode(_ node: Node) -> Bool {
        let concreteType = type(of: node)
        return concreteType == Element.self
            || concreteType == FormElement.self
            || concreteType == Document.self
            || concreteType == TextNode.self
            || concreteType == Comment.self
            || concreteType == DataNode.self
            || concreteType == DocumentType.self
            || concreteType == XmlDeclaration.self
    }

    /// Attempts to batch-detach `children` from their current built-in parents in O(N + M).
    /// Returns false without mutating if any custom subclass, cached selector snapshot,
    /// duplicate entry, or inconsistent sibling index requires the sequential path.
    private func canBatchReparent(_ children: [Node]) -> Bool {
        guard children.count > 1,
              Self.isBuiltInMutationContainer(self),
              (self as? Element)?.selectorResultCache == nil else {
            return false
        }
        var checkedAncestors = Set<ObjectIdentifier>()
        func hasOnlyBuiltInAncestors(startingAt node: Node) -> Bool {
            var current: Node? = node
            while let ancestor = current {
                guard checkedAncestors.insert(ObjectIdentifier(ancestor)).inserted else { break }
                guard Self.isBuiltInMutationContainer(ancestor),
                      (ancestor as? Element)?.selectorResultCache == nil else {
                    return false
                }
                current = ancestor.parentNode
            }
            return true
        }
        guard hasOnlyBuiltInAncestors(startingAt: self) else {
            return false
        }
        var seen = Set<ObjectIdentifier>()
        seen.reserveCapacity(children.count)
        for child in children {
            guard seen.insert(ObjectIdentifier(child)).inserted else { return false }
            guard Self.isBuiltInMutationNode(child) else { return false }
            if let element = child as? Element, element.selectorResultCache != nil {
                return false
            }
            if let oldParent = child.parentNode {
                guard hasOnlyBuiltInAncestors(startingAt: oldParent),
                      oldParent.childNodes.indices.contains(child.siblingIndex),
                      oldParent.childNodes[child.siblingIndex] === child else {
                    return false
                }
            }
        }
        return true
    }

    /// Detaches all nodes in `children` that currently have a parent, compacting each
    /// affected parent at most once.
    private func batchDetachFromCurrentParents(_ children: [Node]) {
        var parentsOrder: [Node] = []
        var groupedByParent: [ObjectIdentifier: [Node]] = [:]
        for child in children {
            guard let oldParent = child.parentNode else { continue }
            let pid = ObjectIdentifier(oldParent)
            if groupedByParent[pid] == nil {
                parentsOrder.append(oldParent)
                groupedByParent[pid] = [child]
            } else {
                groupedByParent[pid]!.append(child)
            }
        }
        let targetDoc = physicalOwnerDocument()
        for oldParent in parentsOrder {
            guard let group = groupedByParent[ObjectIdentifier(oldParent)] else { continue }
            let oldParentBulk = oldParent.isInBulkBuild()
            let oldDoc = oldParent.documentBeforeDetachment()
            let preserveBuffer: SourceBuffer? = (oldDoc != nil && oldDoc !== targetDoc) ? oldDoc?.sourceBuffer : nil
            var removedIds = Set<ObjectIdentifier>()
            removedIds.reserveCapacity(group.count)
            var minIndex = oldParent.childNodes.count
            var hadElement = false
            for child in group where child.parentNode === oldParent {
                removedIds.insert(ObjectIdentifier(child))
                if child.siblingIndex < minIndex {
                    minIndex = child.siblingIndex
                }
                if let preserveBuffer {
                    child.preserveSourceBuffer(preserveBuffer)
                }
                if let childEl = child as? Element {
                    hadElement = true
                    let prevSuppress = childEl.suppressQueryIndexDirty
                    childEl.suppressQueryIndexDirty = true
                    childEl.parentNode = nil
                    childEl.suppressQueryIndexDirty = prevSuppress
                    if !prevSuppress && !oldParentBulk {
                        childEl.isTagQueryIndexDirty = true
                        childEl.tagQueryIndexIsComplete = false
                        childEl.isClassQueryIndexDirty = true
                        childEl.isIdQueryIndexDirty = true
                        childEl.isAttributeQueryIndexDirty = true
                        childEl.isAttributeValueQueryIndexDirty = true
                        childEl.invalidateSelectorResultCache()
                    }
                } else {
                    child.parentNode = nil
                }
            }
            guard !removedIds.isEmpty else { continue }
            var writeIdx = minIndex
            for readIdx in minIndex..<oldParent.childNodes.count {
                let candidate = oldParent.childNodes[readIdx]
                if !removedIds.contains(ObjectIdentifier(candidate)) {
                    if writeIdx != readIdx {
                        oldParent.childNodes[writeIdx] = candidate
                    }
                    writeIdx += 1
                }
            }
            oldParent.childNodes.removeSubrange(writeIdx..<oldParent.childNodes.count)
            oldParent.reindexChildren(minIndex)
            oldParent.markSourceDirty()
            if hadElement, let oldEl = oldParent as? Element {
                oldEl.markQueryIndexesDirty()
            }
            if !oldParentBulk {
                oldParent.textMutationRoot().textMutationVersion &+= removedIds.count
            }
        }
        if let targetDoc {
            for child in children {
                child.inheritHTMLBase(from: self, in: targetDoc)
            }
        }
    }

    @inline(__always)
    public func addChildren(_ children: [Node]) throws {
        guard !children.isEmpty else { return }
        // Validate the whole batch before detaching any input from its current tree.
        try validateChildInsertionBatch(children)
        let selfBulk = isInBulkBuild()
        if canBatchReparent(children) {
            batchDetachFromCurrentParents(children)
            let startIndex = childNodes.count
            childNodes.append(contentsOf: children)
            var addedElement = false
            for (offset, child) in children.enumerated() {
                if let childEl = child as? Element {
                    addedElement = true
                    let prevSuppress = childEl.suppressQueryIndexDirty
                    childEl.setParentNodeBulk(self)
                    if !prevSuppress && !selfBulk {
                        childEl.isTagQueryIndexDirty = true
                        childEl.tagQueryIndexIsComplete = false
                        childEl.isClassQueryIndexDirty = true
                        childEl.isIdQueryIndexDirty = true
                        childEl.isAttributeQueryIndexDirty = true
                        childEl.isAttributeValueQueryIndexDirty = true
                        childEl.invalidateSelectorResultCache()
                    }
                } else {
                    child.setParentNodeBulk(self)
                }
                child.setSiblingIndex(startIndex + offset)
                child.markSourceDirty()
            }
            if addedElement, let selfEl = self as? Element {
                selfEl.markQueryIndexesDirty()
            }
            markSourceDirty()
            if !selfBulk {
                bumpTextMutationVersion()
            }
            return
        }
        for child in children {
            try reparentChildOwned(child)
            childNodes.append(child)
            child.setSiblingIndex(childNodes.count - 1)
            child.markSourceDirty()
        }
        markSourceDirty()
        if !selfBulk {
            bumpTextMutationVersion()
        }
    }
    
    @inline(__always)
    public func addChildren(_ index: Int, _ children: Node...) throws {
        try addChildren(index, children)
    }
    
    @inline(__always)
    public func addChildren(_ index: Int, _ children: [Node]) throws {
        try Validate.isTrue(val: index >= 0 && index <= childNodes.count, msg: "Insert position out of bounds.")
        guard !children.isEmpty else { return }
        try validateChildInsertionBatch(children)
        let selfBulk = isInBulkBuild()
        if canBatchReparent(children) {
            var adjustedIndex = index
            for input in children where input.parentNode === self && input.siblingIndex < index {
                adjustedIndex -= 1
            }
            batchDetachFromCurrentParents(children)
            childNodes.insert(contentsOf: children, at: adjustedIndex)
            var addedElement = false
            for input in children {
                if let childEl = input as? Element {
                    addedElement = true
                    let prevSuppress = childEl.suppressQueryIndexDirty
                    childEl.setParentNodeBulk(self)
                    if !prevSuppress && !selfBulk {
                        childEl.isTagQueryIndexDirty = true
                        childEl.tagQueryIndexIsComplete = false
                        childEl.isClassQueryIndexDirty = true
                        childEl.isIdQueryIndexDirty = true
                        childEl.isAttributeQueryIndexDirty = true
                        childEl.isAttributeValueQueryIndexDirty = true
                        childEl.invalidateSelectorResultCache()
                    }
                } else {
                    input.setParentNodeBulk(self)
                }
            }
            reindexChildren(adjustedIndex)
            for input in children {
                input.markSourceDirty()
            }
            if addedElement, let selfEl = self as? Element {
                selfEl.markQueryIndexesDirty()
            }
            markSourceDirty()
            if !selfBulk {
                bumpTextMutationVersion()
            }
            return
        }
        var insertionIndex = index
        for input in children.reversed() {
            // The insertion gap belongs to the original list. Removing an earlier
            // sibling shifts that gap left before inserting at it.
            if input.parentNode === self, let oldIndex = indexOfChild(input), oldIndex < insertionIndex {
                insertionIndex -= 1
            }
            try reparentChildOwned(input)
            childNodes.insert(input, at: insertionIndex)
            reindexChildren(insertionIndex)
            input.markSourceDirty()
        }
        markSourceDirty()
        if !selfBulk {
            bumpTextMutationVersion()
        }
    }

    @inline(__always)
    public func reparentChild(_ child: Node) throws {
        // setParentNode validates before removing the old parent link.
        try child.setParentNode(self)
    }

    // A move can change a link's base even when neither tree contains a
    // <base> element. Update only the incoming subtree. If the edit changes
    // the winning <base>, the document refresh runs after insertion as usual.
    @usableFromInline
    internal func inheritHTMLBase(from parent: Node, in destination: Document? = nil) {
        guard !hasExplicitBaseUri, let inherited = parent.baseUri, baseUri != inherited,
              let document = destination ?? parent.physicalOwnerDocument(),
              !document.parsedAsXml, !document.isBulkBuilding else { return }
        document.applyHTMLBase(inherited, to: self)
    }

    /// Reparents a child that the caller immediately inserts into `self.childNodes`.
    @inline(__always)
    @usableFromInline
    internal func reparentChildOwned(_ child: Node) throws {
        try validateChildInsertion(child)
        if let oldParent = child.parentNode {
            child.preserveSourceBufferAcrossDocumentAdoption(to: self)
            try oldParent.removeChild(child, preserveSourceBufferOnDetachment: false)
        }
        child.inheritHTMLBase(from: self)
        child.setOwnedParentNode(self)
    }

    @inline(__always)
    @usableFromInline
    internal func validateChildInsertion(_ child: Node) throws {
        // A leaf cannot be an ancestor. Keep the common detached-leaf path cheap.
        try Validate.isTrue(val: child !== self &&
            (!child.hasChildNodes() || !child.isAncestor(of: self)),
            msg: "A node cannot contain itself or one of its ancestors.")
    }

    /// Validates a batch of children in O(N + D) instead of walking `self`'s ancestors
    /// once per non-leaf child (O(N * D)).
    @inline(__always)
    private func validateChildInsertionBatch(_ children: [Node]) throws {
        if children.count <= 1 {
            for child in children { try validateChildInsertion(child) }
            return
        }
        var nonLeafIds: Set<ObjectIdentifier>? = nil
        var firstNonLeaf: Node? = nil
        for child in children {
            try Validate.isTrue(val: child !== self,
                msg: "A node cannot contain itself or one of its ancestors.")
            if child.hasChildNodes() {
                if let first = firstNonLeaf {
                    if nonLeafIds == nil {
                        nonLeafIds = Set<ObjectIdentifier>()
                        nonLeafIds?.reserveCapacity(children.count)
                        nonLeafIds?.insert(ObjectIdentifier(first))
                    }
                    nonLeafIds?.insert(ObjectIdentifier(child))
                } else {
                    firstNonLeaf = child
                }
            }
        }
        if let nonLeafIds {
            var current = parentNode
            while let ancestor = current {
                if nonLeafIds.contains(ObjectIdentifier(ancestor)) {
                    try Validate.fail(msg: "A node cannot contain itself or one of its ancestors.")
                }
                current = ancestor.parentNode
            }
        } else if let firstNonLeaf {
            try Validate.isTrue(val: !firstNonLeaf.isAncestor(of: self),
                msg: "A node cannot contain itself or one of its ancestors.")
        }
    }

    /// Detaches a sibling group after Elements.remove() has ruled out callbacks
    /// from selected elements, ancestors, selection storage, and cached snapshots.
    /// Compacts once for monotonic sibling order; otherwise preserves remove() order.
    internal func removeChildren(_ nodes: ArraySlice<Element>) throws {
        var removed = Set<ObjectIdentifier>()
        var firstIndex = childNodes.count
        var previousIndex: Int?
        var ascending = true
        var descending = true
        for node in nodes where node.parentNode === self {
            guard removed.insert(ObjectIdentifier(node)).inserted else { continue }
            if let previousIndex {
                ascending = ascending && previousIndex < node.siblingIndex
                descending = descending && previousIndex > node.siblingIndex
            }
            previousIndex = node.siblingIndex
            firstIndex = min(firstIndex, node.siblingIndex)
        }
        guard !removed.isEmpty else { return }
        // Detached nodes retain the index they had when remove() ran. A
        // shuffled selection requires sequential removal to preserve those
        // public values; ordinary selector results stay on the linear path.
        if !ascending && !descending {
            for node in nodes { try node.remove() }
            return
        }
        let oldSourceBuffer = documentBeforeDetachment()?.sourceBuffer
        var removedCount = 0
        for node in nodes where node.parentNode === self {
            if let oldSourceBuffer {
                node.preserveSourceBuffer(oldSourceBuffer)
            }
            if ascending { node.siblingIndex -= removedCount }
            node.parentNode = nil
            removedCount += 1
        }
        // The prefix is unchanged. In particular, removing a few tail nodes
        // must not scan a potentially large list of preceding siblings.
        var destination = firstIndex
        for index in firstIndex..<childNodes.count {
            let child = childNodes[index]
            if !removed.contains(ObjectIdentifier(child)) {
                childNodes[destination] = child
                destination += 1
            }
        }
        childNodes.removeSubrange(destination..<childNodes.count)
        reindexChildren(firstIndex)
        markSourceDirty()
        if let element = self as? Element {
            element.markQueryIndexesDirty()
        }
        // Preserve the public token produced by sequential removal, including
        // after a subtree becomes its own root, with only one ancestor walk.
        let root = textMutationRoot()
        root.textMutationVersion &+= removedCount
    }

    /// Unwraps a monotonic sibling group in one O(parentChildren + promotedChildren) pass.
    internal func unwrapChildren(_ nodes: ArraySlice<Element>) throws {
        var targetIds = Set<ObjectIdentifier>()
        var firstIndex = childNodes.count
        var previousIndex: Int?
        var ascending = true
        var descending = true
        var totalPromoted = 0
        for node in nodes where node.parentNode === self {
            guard targetIds.insert(ObjectIdentifier(node)).inserted else {
                // Duplicate entries must preserve sequential unwrap() error semantics.
                for element in nodes { try element.unwrap() }
                return
            }
            for child in node.childNodes {
                guard Self.isBuiltInMutationNode(child) else {
                    for element in nodes { try element.unwrap() }
                    return
                }
                if let childEl = child as? Element, childEl.selectorResultCache != nil {
                    for element in nodes { try element.unwrap() }
                    return
                }
            }
            if let previousIndex {
                ascending = ascending && previousIndex < node.siblingIndex
                descending = descending && previousIndex > node.siblingIndex
            }
            previousIndex = node.siblingIndex
            firstIndex = min(firstIndex, node.siblingIndex)
            totalPromoted += node.childNodes.count
        }
        guard !targetIds.isEmpty else { return }
        if !ascending && !descending {
            for node in nodes { try node.unwrap() }
            return
        }

        var versionBumps = 0
        var runningDelta = 0
        var orderedTargets: [Element] = []
        orderedTargets.reserveCapacity(targetIds.count)
        var seen = Set<ObjectIdentifier>()
        for node in nodes where node.parentNode === self {
            guard seen.insert(ObjectIdentifier(node)).inserted else { continue }
            orderedTargets.append(node)
        }
        for node in orderedTargets {
            let promotedCount = node.childNodes.count
            if ascending {
                node.siblingIndex = node.siblingIndex + runningDelta + promotedCount
                runningDelta += promotedCount - 1
            } else {
                node.siblingIndex = node.siblingIndex + promotedCount
            }
            versionBumps += promotedCount == 0 ? 1 : (promotedCount + 2)
        }

        let oldSourceBuffer = documentBeforeDetachment()?.sourceBuffer
        let selfBulk = isInBulkBuild()
        var rebuilt: [Node] = []
        rebuilt.reserveCapacity((childNodes.count - firstIndex) - targetIds.count + totalPromoted)
        for idx in firstIndex..<childNodes.count {
            let current = childNodes[idx]
            if targetIds.contains(ObjectIdentifier(current)) {
                let promoted = current.childNodes
                current.childNodes.removeAll(keepingCapacity: false)
                if let oldSourceBuffer {
                    current.preserveSourceBuffer(oldSourceBuffer)
                }
                if let currentEl = current as? Element {
                    let prevSuppress = currentEl.suppressQueryIndexDirty
                    currentEl.suppressQueryIndexDirty = true
                    currentEl.parentNode = nil
                    currentEl.suppressQueryIndexDirty = prevSuppress
                    if !prevSuppress && !selfBulk {
                        currentEl.isTagQueryIndexDirty = true
                        currentEl.tagQueryIndexIsComplete = false
                        currentEl.isClassQueryIndexDirty = true
                        currentEl.isIdQueryIndexDirty = true
                        currentEl.isAttributeQueryIndexDirty = true
                        currentEl.isAttributeValueQueryIndexDirty = true
                        currentEl.invalidateSelectorResultCache()
                    }
                } else {
                    current.parentNode = nil
                }
                for child in promoted {
                    if let childEl = child as? Element {
                        let prevSuppress = childEl.suppressQueryIndexDirty
                        childEl.setParentNodeBulk(self)
                        if !prevSuppress && !selfBulk {
                            childEl.isTagQueryIndexDirty = true
                            childEl.tagQueryIndexIsComplete = false
                            childEl.isClassQueryIndexDirty = true
                            childEl.isIdQueryIndexDirty = true
                            childEl.isAttributeQueryIndexDirty = true
                            childEl.isAttributeValueQueryIndexDirty = true
                            childEl.invalidateSelectorResultCache()
                        }
                    } else {
                        child.setParentNodeBulk(self)
                    }
                    child.markSourceDirty()
                    rebuilt.append(child)
                }
            } else {
                rebuilt.append(current)
            }
        }
        childNodes.replaceSubrange(firstIndex..<childNodes.count, with: rebuilt)
        reindexChildren(firstIndex)
        markSourceDirty()
        if let element = self as? Element {
            element.markQueryIndexesDirty()
        }
        textMutationRoot().textMutationVersion &+= versionBumps
    }

    /// Inserts parsed HTML before or after a sibling group in one O(parentChildren + totalInserted) pass.
    internal func insertSiblingHtmlBatch(_ nodes: ArraySlice<Element>, html: String, before: Bool) throws {
        var firstIndex = childNodes.count
        var insertionsByIndex: [Int: [Node]] = [:]
        var totalInserted = 0
        var versionBumps = 0
        var anyInsertedElement = false
        let context = self as? Element

        for node in nodes where node.parentNode === self {
            let idx = node.siblingIndex
            if idx < firstIndex { firstIndex = idx }
            let parsed = try Parser.parseMutationFragment(html.utf8Array, context, getBaseUriUTF8())
            guard !parsed.isEmpty else { continue }
            versionBumps += 1
            totalInserted += parsed.count
            for child in parsed where child is Element {
                anyInsertedElement = true
                break
            }
            if before {
                insertionsByIndex[idx, default: []].append(contentsOf: parsed)
            } else {
                // Sequential `.after` on the same element prepends each later batch right after the element.
                if let existing = insertionsByIndex[idx] {
                    insertionsByIndex[idx] = parsed + existing
                } else {
                    insertionsByIndex[idx] = parsed
                }
            }
        }
        guard totalInserted > 0 else { return }

        var rebuilt: [Node] = []
        rebuilt.reserveCapacity((childNodes.count - firstIndex) + totalInserted)
        for idx in firstIndex..<childNodes.count {
            let current = childNodes[idx]
            if before, let batch = insertionsByIndex[idx] {
                for child in batch {
                    child.setParentNodeBulk(self)
                    child.markSourceDirty()
                    rebuilt.append(child)
                }
            }
            rebuilt.append(current)
            if !before, let batch = insertionsByIndex[idx] {
                for child in batch {
                    child.setParentNodeBulk(self)
                    child.markSourceDirty()
                    rebuilt.append(child)
                }
            }
        }
        childNodes.replaceSubrange(firstIndex..<childNodes.count, with: rebuilt)
        reindexChildren(firstIndex)
        markSourceDirty()
        if anyInsertedElement, let element = self as? Element {
            element.markQueryIndexesDirty()
        }
        textMutationRoot().textMutationVersion &+= versionBumps
    }

    @usableFromInline
    internal func reindexChildren(_ start: Int) {
        for (index, node) in childNodes[start...].enumerated() {
            node.siblingIndex = start + index
        }
    }
    
    /**
     Retrieves this node's sibling nodes. Similar to `node.parent.getChildNodes()`, but does not
     include this node (a node is not a sibling of itself).
     - returns: node siblings. If the node has no parent, returns an empty list.
     */
    open func siblingNodes() -> Array<Node> {
        guard let parent = parentNode, parent.indexOfChild(self) != nil else { return [] }
        let nodes = parent.childNodes
        var siblings: Array<Node> = Array<Node>()
        siblings.reserveCapacity(nodes.count - 1)
        for node in nodes where node !== self {
            siblings.append(node)
        }
        
        return siblings
    }

    @inline(__always)
    internal func hasSiblingNodes() -> Bool {
        guard let parent = parentNode else { return false }
        return parent.childNodes.count > 1 && parent.indexOfChild(self) != nil
    }
    
    /**
     Get this node's next sibling.
     - returns: next sibling, or `nil` if this is the last sibling
     */
    @inline(__always)
    open func nextSibling() -> Node? {
        guard let parent = parentNode, let index = parent.indexOfChild(self),
              index + 1 < parent.childNodes.count else { return nil }
        return parent.childNodes[index + 1]
    }
    
    @inline(__always)
    open func hasNextSibling() -> Bool {
        guard let parent = parentNode, let index = parent.indexOfChild(self) else { return false }
        return index + 1 < parent.childNodes.count
    }
    
    /**
     Get this node's previous sibling.
     - returns: the previous sibling, or `nil` if this is the first sibling
     */
    @inline(__always)
    open func previousSibling() -> Node? {
        guard let parent = parentNode, let index = parent.indexOfChild(self), index > 0 else { return nil }
        return parent.childNodes[index - 1]
    }
    
    @inline(__always)
    public func setSiblingIndex(_ siblingIndex: Int) {
        self.siblingIndex = siblingIndex
    }
    
    /**
     Perform a depth-first traversal through this node and its descendants.
     - parameter nodeVisitor: the visitor callbacks to perform on each node
     - returns: this node, for chaining
     */
    @discardableResult
    @inline(__always)
    open func traverse(_ nodeVisitor: NodeVisitor) throws -> Node {
        let traversor: NodeTraversor = NodeTraversor(nodeVisitor)
        try traversor.traverse(self)
        return self
    }
    
    /**
     Get the outer HTML of this node.
     - returns: HTML
     */
    @inline(__always)
    open func outerHtml() throws -> String {
        let accum = StringBuilder.acquire(estimatedOuterHtmlCapacity())
        defer { StringBuilder.release(accum) }
        try outerHtml(accum)
        return accum.toString()
    }
    
    @inline(__always)
    public func outerHtml(_ accum: StringBuilder) throws {
        try outerHtmlFast(accum, 0, getOutputSettings(), allowRawSource: true)
    }

    @inline(__always)
    @usableFromInline
    internal func outerHtmlUTF8Internal() throws -> [UInt8] {
        let accum = StringBuilder.acquire(estimatedOuterHtmlCapacity())
        defer { StringBuilder.release(accum) }
        try outerHtmlFast(accum, 0, getOutputSettings(), allowRawSource: true)
        return Array(accum.buffer)
    }

    @inline(__always)
    @usableFromInline
    internal func outerHtmlUTF8Internal(_ out: OutputSettings, allowRawSource: Bool) throws -> [UInt8] {
        let accum = StringBuilder.acquire(estimatedOuterHtmlCapacity())
        defer { StringBuilder.release(accum) }
        try outerHtmlFast(accum, 0, out, allowRawSource: allowRawSource)
        return Array(accum.buffer)
    }

    @inline(__always)
    @usableFromInline
    internal func estimatedOuterHtmlCapacity() -> Int {
        guard let range = sourceRange, range.isValid else {
            return 1024
        }
        let length = range.end - range.start
        if length <= 0 {
            return 1024
        }
        return min(max(1024, length), 1_048_576)
    }
    
    // if this node has no document (or parent), retrieve the default output settings
    func getOutputSettings() -> OutputSettings {
        return ownerDocument()?.outputSettings() ?? OutputSettings()
    }
    
    /**
     Get the outer HTML of this node.
     - parameter accum: accumulator to place HTML into
     @throws IOException if appending to the given accumulator fails.
     */
    func outerHtmlHead(_ accum: StringBuilder, _ depth: Int, _ out: OutputSettings) throws {
        preconditionFailure("This method must be overridden")
    }
    
    func outerHtmlTail(_ accum: StringBuilder, _ depth: Int, _ out: OutputSettings) throws {
        preconditionFailure("This method must be overridden")
    }

    @inline(__always)
    private func rawSourceSlice(
        _ out: OutputSettings,
        allowRawSource: Bool,
        cachedDocument: Document?,
        useCachedDocument: Bool
    ) -> ArraySlice<UInt8>? {
        guard allowRawSource,
              !out.prettyPrint(),
              !sourceRangeDirty,
              sourceRangeIsComplete,
              let range = sourceRange,
              range.isValid,
              let doc = useCachedDocument ? cachedDocument : ownerDocument(),
              let source = sourceBuffer ?? doc.sourceBuffer
        else {
            return nil
        }
        if !out.canReuseSource(parsedAsXml: source.parsedAsXml)
            || range.end > source.bytes.count {
            return nil
        }
        return source.bytes[range.start..<range.end]
    }

    @inline(__always)
    @usableFromInline
    internal func sourceSliceUTF8() -> ArraySlice<UInt8>? {
        guard let range = sourceRange,
              range.isValid,
              let source = sourceBuffer?.bytes ?? ownerDocument()?.sourceBuffer?.bytes,
              range.end <= source.count
        else {
            return nil
        }
        return source[range.start..<range.end]
    }

    private struct SerializationFrame {
        let node: Node
        let children: [Node]
        var nextChild: Int
        let childPreserveWhitespace: Bool
        let childHasCustomAncestor: Bool
        let childDocument: Document?
    }

    @inline(__always)
    internal func outerHtmlFast(_ accum: StringBuilder, _ depth: Int, _ out: OutputSettings, allowRawSource: Bool) throws {
        // Keep continuations on the heap rather than recursing once per DOM level.
        // Snapshot each parent's children after its head callback, just as the
        // recursive for-in traversal did. Each frame represents one active ancestor,
        // so its stack position determines depth without storing it separately.
        let initialDocument = ownerDocument()
        let initialPreserveWhitespace = Element.preserveWhitespace(parentNode)
        var frames: [SerializationFrame] = []
        var current: Node? = self
        var currentPreserveWhitespace = initialPreserveWhitespace
        var currentHasCustomAncestor = false
        var currentDocument = initialDocument
        while let node = current {
            let nodeDepth = depth + frames.count
            let nodeIsBuiltIn = Self.isBuiltInMutationNode(node)
            let useCachedContext = !currentHasCustomAncestor && nodeIsBuiltIn
            let effectiveDocument = (node as? Document) ?? currentDocument
            if let raw = node.rawSourceSlice(
                out,
                allowRawSource: allowRawSource,
                cachedDocument: effectiveDocument,
                useCachedDocument: useCachedContext
            ) {
                accum.append(raw)
            } else {
                if useCachedContext, let textNode = node as? TextNode, type(of: textNode) == TextNode.self {
                    textNode.outerHtmlHead(accum, nodeDepth, out, preserveWhitespace: currentPreserveWhitespace)
                } else {
                    try node.outerHtmlHead(accum, nodeDepth, out)
                }
                let children = node.childNodes
                if let first = children.first {
                    let nextPreserve: Bool
                    if currentPreserveWhitespace {
                        nextPreserve = true
                    } else if let element = node as? Element {
                        nextPreserve = element._tag.preserveWhitespace()
                    } else {
                        nextPreserve = false
                    }
                    let nextHasCustom = currentHasCustomAncestor || !nodeIsBuiltIn
                    frames.append(SerializationFrame(
                        node: node,
                        children: children,
                        nextChild: 1,
                        childPreserveWhitespace: nextPreserve,
                        childHasCustomAncestor: nextHasCustom,
                        childDocument: effectiveDocument
                    ))
                    current = first
                    currentPreserveWhitespace = nextPreserve
                    currentHasCustomAncestor = nextHasCustom
                    currentDocument = effectiveDocument
                    continue
                }
                try node.outerHtmlTail(accum, nodeDepth, out)
            }

            current = nil
            while let frame = frames.last {
                if frame.nextChild < frame.children.count {
                    current = frame.children[frame.nextChild]
                    currentPreserveWhitespace = frame.childPreserveWhitespace
                    currentHasCustomAncestor = frame.childHasCustomAncestor
                    currentDocument = frame.childDocument
                    frames[frames.count - 1].nextChild += 1
                    break
                }
                frames.removeLast()
                try frame.node.outerHtmlTail(accum, depth + frames.count, out)
            }
        }
    }

    @inline(__always)
    internal func outerHtmlFastWithoutSourceReuse(
        _ accum: StringBuilder,
        _ depth: Int,
        _ out: OutputSettings
    ) throws {
        try outerHtmlFast(accum, depth, out, allowRawSource: false)
    }
    
    /**
     Write this node and its children to the given ``StringBuilder``.
     
     - parameter appendable: the ``StringBuilder`` to write to.
     - returns: the supplied StringBuilder, for chaining.
     */
    @inline(__always)
    open func html(_ appendable: StringBuilder)throws -> StringBuilder {
        try outerHtml(appendable)
        return appendable
    }
    
    @inline(__always)
    public func indent(_ accum: StringBuilder, _ depth: Int, _ out: OutputSettings) {
        accum.appendNewline()
        let indentAmount = Int(out.indentAmount())
        guard depth > 0 && indentAmount > 0 else { return }
        let maxPadding = out.maxPaddingWidth()
        let padding: Int
        if maxPadding >= 0 {
            let maxDepthBeforeClamp = maxPadding / indentAmount
            padding = depth > maxDepthBeforeClamp ? maxPadding : (depth * indentAmount)
        } else {
            padding = depth * indentAmount
        }
        accum.appendSpaces(padding)
    }
    
    /**
     Check if this node is the same instance of another (object identity test).
     - parameter o: other object to compare to
     - returns: true if the content of this node is the same as the other
     - seealso: ``hasSameValue(_:)``
     */
    
    @inline(__always)
    open func equals(_ o: Node) -> Bool {
        // implemented just so that javadoc is clear this is an identity test
        return self === o
    }
    
    /**
     Check if this node is has the same content as another node. A node is considered the same if its name, attributes and content match the
     other node; particularly its position in the tree does not influence its similarity.
     - parameter o: other object to compare to
     - returns: true if the content of this node is the same as the other
     */
    @inline(__always)
    open func hasSameValue(_ o: Node)throws->Bool {
        if (self === o) {return true}
        //        if (type(of:self) != type(of: o))
        //        {
        //            return false
        //        }
        
        return try self.outerHtml() ==  o.outerHtml()
    }
    
    /**
     Create a stand-alone, deep copy of this node, and all of its children. The cloned node will have no siblings or
     parent node. As a stand-alone object, any changes made to the clone or any of its children will not impact the
     original node.
     
     The cloned node may be adopted into another Document or node structure using ``Element/appendChild(_:)``.
     - returns: stand-alone cloned node
     */
    @inline(__always)
    public func copy(with zone: NSZone? = nil) -> Any {
        return copy(clone: Node(skipChildReserve: !hasChildNodes()))
    }
    
    @inline(__always)
    public func copy(parent: Node?) -> Node {
        let clone = Node(skipChildReserve: !hasChildNodes())
        return copy(clone: clone, parent: parent)
    }

    /// Internal shallow clone used by deep-copy to avoid copying childNodes.
    @inline(__always)
    func copyForDeepClone(parent: Node?) -> Node {
        let clone = Node(skipChildReserve: !hasChildNodes())
        return copy(clone: clone, parent: parent, copyChildren: false, rebuildIndexes: false, suppressQueryIndexDirty: true, isOwnedByParent: true)
    }
    
    public func copy(clone: Node) -> Node {
        let thisClone = copy(clone: clone, parent: nil, copyChildren: true, rebuildIndexes: false, suppressQueryIndexDirty: false) // splits for orphan
        
        // BFS clone using index-based queue, preserving original nodes to avoid extra array copies.
        var queue: [(Node, Node)] = [(self, thisClone)]
        queue.reserveCapacity(8)
        var formCopies: [(FormElement, FormElement)] = []
        if let form = self as? FormElement, let formClone = thisClone as? FormElement {
            formCopies.append((form, formClone))
        }
        var idx = 0
        while idx < queue.count {
            let (originalParent, cloneParent) = queue[idx]
            idx += 1
            
            let originalChildren = originalParent.childNodes
            if !originalChildren.isEmpty {
                var newChildren: [Node] = []
                newChildren.reserveCapacity(originalChildren.count)
                for child in originalChildren {
                    let childClone = child.copyForDeepClone(parent: cloneParent)
                    newChildren.append(childClone)
                    if let form = child as? FormElement, let formClone = childClone as? FormElement {
                        formCopies.append((form, formClone))
                    }
                    if child.hasChildNodes() {
                        queue.append((child, childClone))
                    }
                }
                cloneParent.childNodes = newChildren
            } else {
                cloneParent.childNodes.removeAll(keepingCapacity: true)
            }
        }
        
        if !formCopies.isEmpty {
            FormElement.rebindClonedControlAssociations(formCopies, clonedParents: queue)
        }
        return thisClone
    }
    
    /**
     * Return a clone of the node using the given parent (which can be `nil`).
     * Not a deep copy of children.
     */
    public func copy(clone: Node, parent: Node?) -> Node {
        return copy(clone: clone, parent: parent, copyChildren: true, rebuildIndexes: true, suppressQueryIndexDirty: false)
    }

    @inline(__always)
    func copy(clone: Node, parent: Node?, copyChildren: Bool, rebuildIndexes: Bool) -> Node {
        return copy(clone: clone, parent: parent, copyChildren: copyChildren, rebuildIndexes: rebuildIndexes, suppressQueryIndexDirty: false)
    }

    @inline(__always)
    func copy(
        clone: Node,
        parent: Node?,
        copyChildren: Bool,
        rebuildIndexes: Bool,
        suppressQueryIndexDirty: Bool,
        isOwnedByParent: Bool = false
    ) -> Node {
        if suppressQueryIndexDirty, let element = clone as? Element {
            element.suppressQueryIndexDirty = true
        }
        if let parent, isOwnedByParent {
            clone.setOwnedParentNode(parent)
        } else {
            clone.parentNode = parent // can be nil, to create an orphan split
        }
        if suppressQueryIndexDirty, let element = clone as? Element {
            element.suppressQueryIndexDirty = false
        }
        clone.siblingIndex = parent == nil ? 0 : siblingIndex
        if let attrs = attributes {
            if attrs.size() == 0 {
                clone.attributes = Attributes()
            } else {
                clone.attributes = attrs.clone()
            }
        } else {
            clone.attributes = nil
        }
        // Only the top-level copy needs to flush pending changes.
        if copyChildren { physicalOwnerDocument()?.refreshHTMLBaseIfNeeded() }
        clone.baseUri = baseUri
        clone.hasExplicitBaseUri = hasExplicitBaseUri
        if copyChildren {
            clone.childNodes = childNodes
        } else {
            clone.childNodes.removeAll(keepingCapacity: true)
        }
        clone.sourceRange = nil
        clone.sourceRangeIsComplete = false
        clone.sourceRangeDirty = true
        clone.sourceBuffer = nil

        if rebuildIndexes, let cloneElement = clone as? Element {
            cloneElement.rebuildQueryIndexesForThisNodeOnly()
        }

        return clone
    }

    @inline(__always)
    func copy(clone: Node, parent: Node?, copyChildren: Bool) -> Node {
        return copy(clone: clone, parent: parent, copyChildren: copyChildren, rebuildIndexes: true, suppressQueryIndexDirty: false)
    }
    
    private class OuterHtmlVisitor: NodeVisitor {
        private var accum: StringBuilder
        private var out: OutputSettings
        static private let text = "#text".utf8Array
        
        init(_ accum: StringBuilder, _ out: OutputSettings) {
            self.accum = accum
            self.out = out
        }
        
        @inline(__always)
        open func head(_ node: Node, _ depth: Int) throws {
            try node.outerHtmlHead(accum, depth, out)
        }
        
        @inline(__always)
        open func tail(_ node: Node, _ depth: Int) throws {
            // When compiling a release optimized swift linux 4.2 version the "saves a void hit."
            // causes a SIL error. Removing optimization on linux until a fix is found.
#if os(Linux)
            try node.outerHtmlTail(accum, depth, out)
#else
            if (!(node.nodeNameUTF8() == OuterHtmlVisitor.text)) { // saves a void hit.
                try node.outerHtmlTail(accum, depth, out)
            }
#endif
        }
    }
    
    /// Returns a Boolean value indicating whether two values are equal.
    ///
    /// Equality is the inverse of inequality. For any values `a` and `b`,
    /// `a == b` implies that `a != b` is `false`.
    ///
    /// - Parameters:
    ///   - lhs: A value to compare.
    ///   - rhs: Another value to compare.
    @inline(__always)
    public static func ==(lhs: Node, rhs: Node) -> Bool {
        return lhs === rhs
    }
    
    /// The hash value.
    ///
    /// Hash values are not guaranteed to be equal across different executions of
    /// your program. Do not save hash values to use during a future execution.
    @inline(__always)
    public func hash(into hasher: inout Hasher) {
        hasher.combine(ObjectIdentifier(self))
    }
}

extension Node: CustomStringConvertible {
    @inline(__always)
    public var description: String {
        do {
            return try outerHtml()
        } catch {
            
        }
        return ""
    }
}

extension Node: CustomDebugStringConvertible {
    private static let space = " "
    public var debugDescription: String {
        do {
            return try String(describing: type(of: self)) + Node.space + outerHtml()
        } catch {
            
        }
        return String(describing: type(of: self))
    }
}
