//
//  Element.swift
//  SwifSoup
//
//  Created by Nabil Chatbi on 29/09/16.
//

import Foundation

// Selector result cache:
// - Segmented LRU (probationary/protected) to favor items reused at least twice.
// - Admission control via a "doorkeeper" (TinyLFU-style) so first-seen items
//   don't immediately enter the cache and churn it. See Einziger & Friedman 2015.
@usableFromInline
final class SelectorResultCache {
    @usableFromInline
    final class LRUNode<Value> {
        let key: String
        var value: Value
        var prev: LRUNode<Value>?
        var next: LRUNode<Value>?

        init(key: String, value: Value) {
            self.key = key
            self.value = value
        }
    }

    @usableFromInline
    final class Storage<Value> {
        let capacity: Int
        private var nodes: [SelectorQueryKey: LRUNode<Value>] = [:]
        private var head: LRUNode<Value>?
        private var tail: LRUNode<Value>?

        init(capacity: Int) {
            self.capacity = max(1, capacity)
        }

        deinit {
            clear()
        }

        @inline(__always)
        func contains(_ key: String) -> Bool {
            return nodes[SelectorQueryKey(key)] != nil
        }

        @inline(__always)
        func get(_ key: String) -> Value? {
            guard let node = nodes[SelectorQueryKey(key)] else { return nil }
            moveToHead(node)
            return node.value
        }

        @inline(__always)
        func set(_ key: String, _ value: Value) -> LRUNode<Value>? {
            if let node = nodes[SelectorQueryKey(key)] {
                node.value = value
                moveToHead(node)
                return nil
            }
            let node = LRUNode(key: key, value: value)
            nodes[SelectorQueryKey(key)] = node
            insertAtHead(node)
            if nodes.count > capacity {
                return popTail()
            }
            return nil
        }

        @inline(__always)
        func remove(_ key: String) -> Value? {
            guard let node = nodes.removeValue(forKey: SelectorQueryKey(key)) else { return nil }
            removeNode(node)
            return node.value
        }

        @inline(__always)
        func popTail() -> LRUNode<Value>? {
            guard let tail else { return nil }
            removeNode(tail)
            nodes.removeValue(forKey: SelectorQueryKey(tail.key))
            return tail
        }

        @inline(__always)
        func clear() {
            // Both links are strong. Break the chain before releasing the map
            // so cached elements are not kept alive by adjacent LRU nodes.
            for node in nodes.values {
                node.prev = nil
                node.next = nil
            }
            nodes.removeAll(keepingCapacity: true)
            head = nil
            tail = nil
        }

        @inline(__always)
        private func insertAtHead(_ node: LRUNode<Value>) {
            node.prev = nil
            node.next = head
            if let head {
                head.prev = node
            } else {
                tail = node
            }
            head = node
        }

        @inline(__always)
        private func moveToHead(_ node: LRUNode<Value>) {
            guard head !== node else { return }
            removeNode(node)
            insertAtHead(node)
        }

        @inline(__always)
        private func removeNode(_ node: LRUNode<Value>) {
            let prev = node.prev
            let next = node.next
            if let prev {
                prev.next = next
            } else {
                head = next
            }
            if let next {
                next.prev = prev
            } else {
                tail = prev
            }
            node.prev = nil
            node.next = nil
        }
    }

    @usableFromInline
    typealias LRUMap = Storage<Elements>

    @usableFromInline
    struct Result {
        let elements: [Element]
        let includesOwner: Bool

        init(elements: [Element], includesOwner: Bool) {
            self.elements = elements
            self.includesOwner = includesOwner
        }

        func materialize(owner: Element) -> Elements {
            if includesOwner {
                return Elements([owner] + elements)
            }
            return Elements(elements)
        }
    }

    @usableFromInline
    let probationary: Storage<Result>
    @usableFromInline
    let protected: Storage<Result>
    private let doorkeeperCapacity: Int
    private var doorkeeper: Set<SelectorQueryKey> = []
    private var doorkeeperOrder: [SelectorQueryKey] = []

    init(capacity: Int) {
        let protectedCap = max(1, (capacity * 3) / 4)
        let probationaryCap = max(1, capacity - protectedCap)
        probationary = Storage(capacity: probationaryCap)
        protected = Storage(capacity: protectedCap)
        doorkeeperCapacity = max(1, capacity)
    }

    @inline(__always)
    func get(_ key: String) -> Result? {
        if let value = protected.get(key) {
            return value
        }
        if let value = probationary.remove(key) {
            if let evicted = protected.set(key, value) {
                _ = probationary.set(evicted.key, evicted.value)
            }
            return value
        }
        return nil
    }

    @inline(__always)
    func put(_ key: String, _ value: Result) {
        if protected.contains(key) {
            _ = protected.set(key, value)
            return
        }
        if probationary.contains(key) {
            _ = probationary.set(key, value)
            return
        }
        let admissionKey = SelectorQueryKey(key)
        if doorkeeper.contains(admissionKey) {
            doorkeeper.remove(admissionKey)
            if let idx = doorkeeperOrder.firstIndex(of: admissionKey) {
                doorkeeperOrder.remove(at: idx)
            }
            _ = probationary.set(key, value)
            return
        }
        doorkeeper.insert(admissionKey)
        doorkeeperOrder.append(admissionKey)
        if doorkeeperOrder.count > doorkeeperCapacity {
            let removed = doorkeeperOrder.removeFirst()
            doorkeeper.remove(removed)
        }
    }

    @inline(__always)
    func clear() {
        probationary.clear()
        protected.clear()
        doorkeeper.removeAll(keepingCapacity: true)
        doorkeeperOrder.removeAll(keepingCapacity: true)
    }
}

// Tracks query-stream locality to detect scan-heavy workloads and bypass caching
// when unique queries overwhelm the cache and hit rate stays low.
@usableFromInline
final class SelectorQueryStats {
    let windowSize: Int
    // Most roots see only a few queries. Grow the history on demand,
    // then overwrite the oldest entry once the window is full.
    private var history: [(query: String, hit: Bool)] = []
    private var index: Int = 0
    private var uniqueCounts: [String: Int] = [:]
    private var hitCount: Int = 0

    init(windowSize: Int) {
        self.windowSize = max(1, windowSize)
    }

    @inline(__always)
    func record(_ query: String, hit: Bool) {
        if history.count < windowSize {
            history.append((query, hit))
        } else {
            let (oldQuery, oldHit) = history[index]
            history[index] = (query, hit)
            index = index + 1 == windowSize ? 0 : index + 1
            if oldHit {
                hitCount &-= 1
            }
            if let count = uniqueCounts[oldQuery] {
                if count <= 1 {
                    uniqueCounts.removeValue(forKey: oldQuery)
                } else {
                    uniqueCounts[oldQuery] = count - 1
                }
            }
        }
        if hit {
            hitCount &+= 1
        }
        uniqueCounts[query, default: 0] &+= 1
    }

    @inline(__always)
    func totalCount() -> Int {
        return history.count
    }

    @inline(__always)
    func uniqueCount() -> Int {
        return uniqueCounts.count
    }

    @inline(__always)
    func hitsInWindow() -> Int {
        return hitCount
    }

    @inline(__always)
    func reset() {
        uniqueCounts.removeAll(keepingCapacity: true)
        hitCount = 0
        index = 0
        history.removeAll(keepingCapacity: true)
    }
}

open class Element: Node {
    var _tag: Tag
    /// HTML tree construction preserves namespace identity across integration points.
    public enum Namespace: String, Sendable {
        /// XML elements outside the three HTML tree-construction vocabularies.
        case other = ""
        case html = "http://www.w3.org/1999/xhtml"
        case svg = "http://www.w3.org/2000/svg"
        case mathml = "http://www.w3.org/1998/Math/MathML"
    }
    @usableFromInline internal var elementNamespace: Namespace = .html
    // XHTML has the HTML namespace even when parsed as XML. Retain that
    // distinction for detached elements and copies without an owner document.
    internal var usesXMLAttributeNames = false
    public func namespace() -> Namespace { elementNamespace }

    internal var consumesInitialLineFeed: Bool {
        elementNamespace == .html && (_tag.tagId == .pre || _tag.tagId == .listing || _tag.tagId == .textarea)
    }

    internal var isHTMLBase: Bool {
        elementNamespace == .html && _tag.getNameNormalUTF8() == UTF8Arrays.base
    }

    internal var mayContainHTMLBase: Bool {
        isHTMLBase || childNodes.contains { $0 is Element }
    }

    internal var isInsideHTMLTemplate: Bool {
        var ancestor = parentNode
        while let node = ancestor {
            if let element = node as? Element, element.elementNamespace == .html,
               element._tag.getNameNormal() == "template" { return true }
            ancestor = node.parentNode
        }
        return false
    }
    
    @usableFromInline
    internal static let classString = "class".utf8Array
    private static let emptyString = "".utf8Array
    @usableFromInline
    internal static let idString = "id".utf8Array
    internal static let rootString = "#root".utf8Array
    /// Build per-key attribute value indexes on-demand to accelerate repeated attribute selectors.
    @usableFromInline
    internal static let dynamicAttributeValueIndexMaxKeys: Int = 8
    @usableFromInline
    internal static let hotAttributeIndexKeys: Set<ByteSlice> = Set([
        "href".utf8Array,
        "src".utf8Array,
        "srcset".utf8Array,
        "data-src".utf8Array,
        "data-srcset".utf8Array,
        "data-original".utf8Array,
        "data-lazy-src".utf8Array,
        "data-lazy-srcset".utf8Array,
        "rel".utf8Array,
        "itemtype".utf8Array,
        "itemprop".utf8Array,
        "property".utf8Array,
        "name".utf8Array,
        "content".utf8Array,
        "role".utf8Array,
        "aria-hidden".utf8Array,
        "type".utf8Array,
        "charset".utf8Array
    ].map { ByteSlice.fromArray($0.lowercased()) })


    /// Lazily-built tag → elements index (normalized lowercase UTF‑8 keys), invalidated on mutations.
    /// Optimizes hot tag selectors while preserving document order.
    @usableFromInline
    internal var normalizedTagNameIndex: [ByteSlice: [Weak<Element>]]? = nil
    @usableFromInline
    internal var isTagQueryIndexDirty: Bool = false
    @usableFromInline
    internal var tagQueryIndexIsComplete: Bool = false
    
    /// Lazily-built class → elements index (normalized lowercase UTF‑8 keys).
    /// Rebuilt on class/DOM mutations to avoid stale results.
    @usableFromInline
    internal var normalizedClassNameIndex: [ByteSlice: [Weak<Element>]]? = nil
    @usableFromInline
    internal var isClassQueryIndexDirty: Bool = false
    
    /// Lazily-built id → elements index (id is case‑insensitive per HTML matching).
    /// Multiple matches are preserved for non‑unique IDs; order is document order.
    @usableFromInline
    internal var normalizedIdIndex: [ByteSlice: [Weak<Element>]]? = nil
    @usableFromInline
    internal var isIdQueryIndexDirty: Bool = false
    
    /// Lazily-built attribute-name → elements index (normalized lowercase UTF‑8 keys).
    /// Keeps full scan out of attribute‑heavy selectors like [href], [data-*].
    @usableFromInline
    internal var normalizedAttributeNameIndex: [ByteSlice: [Weak<Element>]]? = nil
    @usableFromInline
    internal var isAttributeQueryIndexDirty: Bool = false

    
    /// Lazily-built attribute-name → (value → elements) index for a curated hot list.
    /// Focused to avoid index build cost dwarfing selector savings.
    @usableFromInline
    internal var normalizedAttributeValueIndex: [ByteSlice: [ByteSlice: [Weak<Element>]]]? = nil
    @usableFromInline
    internal var isAttributeValueQueryIndexDirty: Bool = false
    /// Tracks dynamically indexed attribute keys (in insertion order) for bounded caching.
    @usableFromInline
    internal var dynamicAttributeValueIndexKeySet: Set<ByteSlice>? = nil
    @usableFromInline
    internal var dynamicAttributeValueIndexKeyOrder: [ByteSlice]? = nil
    @usableFromInline
    internal var suppressQueryIndexDirty: Bool = false

    /// Small SLRU cache for selector results on this root, invalidated on mutations.
    @usableFromInline
    internal static let selectorResultCacheCapacity: Int = 256
    @usableFromInline
    internal static let selectorResultCacheScanWindowMultiplier: Int = 2
    @usableFromInline
    internal static let selectorResultCacheScanUniqueThresholdNumerator: Int = 3
    @usableFromInline
    internal static let selectorResultCacheScanUniqueThresholdDenominator: Int = 2
    @usableFromInline
    internal static let selectorResultCacheScanHitRatePermille: Int = 20 // 2%
    @usableFromInline
    internal var selectorResultCache: SelectorResultCache? = nil
    @usableFromInline
    internal var selectorResultTextVersion: Int = 0
    @usableFromInline
    internal var selectorCacheBypassRemaining: Int = 0
    @usableFromInline
    internal var selectorQueryStats: SelectorQueryStats? = nil
    @usableFromInline
    internal weak var selectorResultCacheRoot: Node? = nil
    
    /// Cached normalized text (UTF‑8) for trim+normalize path.
    /// NOTE: Removed text cache; keep no per-node cache state here.
    
    
    /**
     Create a new, standalone Element. (Standalone in that is has no parent.)
     
     - parameter tag: tag of this element
     - parameter baseUri: the base URI
     - parameter attributes: initial attributes
     - parameter skipChildReserve: Whether to skip reserving space for children in advance.
     - seealso: ``appendChild(_:)``, ``appendElement(_:)``
     */
    public convenience init(_ tag: Tag, _ baseUri: String, _ attributes: Attributes, skipChildReserve: Bool = false) {
        self.init(tag, baseUri.utf8Array, attributes, skipChildReserve: skipChildReserve)
    }
    
    public init(_ tag: Tag, _ baseUri: [UInt8], _ attributes: Attributes, skipChildReserve: Bool = false) {
        self._tag = tag
        super.init(baseUri, attributes: attributes, skipChildReserve: skipChildReserve)
    }
    /**
     Create a new Element from a tag and a base URI.
     
     - parameter tag: element tag
     - parameter baseUri: the base URI of this element. It is acceptable for the base URI to be an empty
       string, but not `nil`.
     - parameter skipChildReserve: Whether to skip reserving space for children in advance.
     - seealso: ``Tag/valueOf(_:_:)-(String,ParseSettings)``
     */
    public convenience init(_ tag: Tag, _ baseUri: String, skipChildReserve: Bool = false) {
        self.init(tag, baseUri.utf8Array, skipChildReserve: skipChildReserve)
    }
    
    public init(_ tag: Tag, _ baseUri: [UInt8], skipChildReserve: Bool = false) {
        self._tag = tag
        super.init(baseUri, attributes: nil, skipChildReserve: skipChildReserve)
    }
    
    public override func nodeNameUTF8() -> [UInt8] {
        return _tag.getNameUTF8()
    }
    
    public override func nodeName() -> String {
        return _tag.getName()
    }
    /**
     Get the name of the tag for this element. E.g. `div`.
     
     - returns: the tag name
     */
    open func tagNameUTF8() -> [UInt8] {
        return _tag.getNameUTF8()
    }
    open func tagNameNormalUTF8() -> [UInt8] {
        return _tag.getNameNormalUTF8()
    }
    open func tagName() -> String {
        return _tag.getName()
    }
    open func tagNameNormal() -> String {
        return _tag.getNameNormal()
    }

    @usableFromInline
    @inline(__always)
    internal func tagNameNormalSlice() -> ByteSlice {
        return _tag.getNameNormalSlice()
    }
    
    /**
     Change the tag of this element. For example, convert a `<span>` to a `<div>` with
     `el.tagName("div")`.
     
     - parameter tagName: new tag name for this element
     - returns: this element, for chaining
     */
    @discardableResult
    public func tagName(_ tagName: [UInt8]) throws -> Element {
        try Validate.notEmpty(string: tagName, msg: "Tag name must not be empty.")
        let wasRawText = serializesAsRawText()
        _tag = try Tag.valueOf(tagName, ParseSettings.preserveCase) // preserve the requested tag case
        if wasRawText != serializesAsRawText() {
            // The same text needs different lexical escaping in its new context.
            // Parent invalidation alone does not prevent clean child-source reuse.
            for child in childNodes where child is TextNode {
                child.markSourceDirty()
            }
        }
        markTagQueryIndexDirty()
        bumpTextMutationVersion()
        markSourceDirty()
        return self
    }
    
    @discardableResult
    public func tagName(_ tagName: String) throws -> Element {
        return try self.tagName(tagName.utf8Array)
    }
    
    /**
     Get the Tag for this element.
     
     - returns: the tag object
     */
    open func tag() -> Tag {
        return _tag
    }

    
    /**
     Test if this element is a block-level element. (E.g. `<div> == true` or an inline element
     `<p> == false`).
     
     - returns: true if block, false if not (and thus inline)
     */
    open func isBlock() -> Bool {
        return _tag.isBlock()
    }
    
    /// Test if this element has child nodes.
    open func isEmpty() -> Bool {
        return childNodes.isEmpty
    }
    
    /**
     Get the `id` attribute of this element.
     
     - returns: The id attribute, if present, or an empty string if not.
     */
    open func id() -> String {
        guard let attributes else { return "" }
        do {
            return try String(decoding: attributes.getIgnoreCaseSlice(key: Element.idString), as: UTF8.self)
        } catch {}
        return ""
    }

    @inline(__always)
    open func idUTF8() -> [UInt8] {
        guard let attributes else { return [] }
        do {
            return try attributes.getIgnoreCaseSlice(key: Element.idString).toArray()
        } catch {}
        return []
    }
    
    // attribute fiddling. create on first access.
    @inline(__always)
    private func ensureAttributes() -> Attributes {
        if let attributes {
            return attributes
        }
        let created = Attributes()
        attributes = created
        return created
    }

    @inline(__always)
    open override func getAttributes() -> Attributes? {
        return ensureAttributes()
    }

    @inline(__always)
    open override func attr(_ attributeKey: [UInt8]) throws -> [UInt8] {
        guard attributes != nil else {
            if Element.isAbsAttributeKey(attributeKey) {
                return try absUrl(attributeKey.substring(UTF8Arrays.absPrefix.count))
            }
            return []
        }
        return try super.attr(attributeKey)
    }

    @inline(__always)
    internal func attrSlice(_ attributeKey: [UInt8]) -> ByteSlice? {
        guard let attributes else { return nil }
        if Element.isAbsAttributeKey(attributeKey) {
            return nil
        }
        if !attributes.hasUppercaseKeys {
            return attributes.valueSliceCaseSensitive(attributeKey)
        }
        // Attribute predicates are case-insensitive even after case-preserving
        // mutation. Keep absence distinct from a present, empty value.
        guard attributes.hasKeyIgnoreCase(key: attributeKey) else { return nil }
        return try? attributes.getIgnoreCaseSlice(key: attributeKey)
    }

    @usableFromInline
    @inline(__always)
    static func isAbsAttributeKey(_ attributeKey: [UInt8]) -> Bool {
        if attributeKey.count < UTF8Arrays.absPrefix.count {
            return false
        }
        @inline(__always)
        func lowerAscii(_ b: UInt8) -> UInt8 {
            return (b >= 65 && b <= 90) ? (b &+ 32) : b
        }
        return lowerAscii(attributeKey[0]) == UTF8Arrays.absPrefix[0] &&
            lowerAscii(attributeKey[1]) == UTF8Arrays.absPrefix[1] &&
            lowerAscii(attributeKey[2]) == UTF8Arrays.absPrefix[2] &&
            attributeKey[3] == UTF8Arrays.absPrefix[3]
    }

    @inline(__always)
    open override func attr(_ attributeKey: String) throws -> String {
        if let lookup = UTF8Arrays.attributeLookup[attributeKey] {
            return try String(decoding: attr(lookup), as: UTF8.self)
        }
        return try String(decoding: attr(attributeKey.utf8Array), as: UTF8.self)
    }

    /// HTML reads are ASCII case-insensitive. Write through the same key
    /// without changing how new attributes or XML names are spelled.
    private func attributeKeyForWrite(_ key: [UInt8]) -> [UInt8] {
        guard elementNamespace == .html, !usesXMLAttributeNames, let attributes,
              attributes.hasUppercaseKeys || Attributes.containsAsciiUppercase(key),
              ownerDocument()?.parsedAsXml != true else { return key }
        return attributes.existingKeyIgnoringCase(key) ?? key
    }
    
    /**
     Set an attribute value on this element. If this element already has an attribute with the
     key, its value is updated; otherwise, a new attribute is added.
     
     - returns: this element
     */
    @discardableResult
    @inline(__always)
    open override func attr(_ attributeKey: [UInt8], _ attributeValue: [UInt8]) throws -> Element {
        try super.attr(attributeKeyForWrite(attributeKey), attributeValue)
        return self
    }
    
    /**
     Set an attribute value on this element. If this element already has an attribute with the
     key, its value is updated; otherwise, a new attribute is added.
     
     - returns: this element
     */
    @discardableResult
    @inline(__always)
    open override func attr(_ attributeKey: String, _ attributeValue: String) throws -> Element {
        let key = UTF8Arrays.attributeLookup[attributeKey] ?? attributeKey.utf8Array
        try super.attr(attributeKeyForWrite(key), attributeValue.utf8Array)
        return self
    }
    
    /**
     Set a boolean attribute value on this element. Setting to `true` sets the attribute value to "" and
     marks the attribute as boolean so no value is written out. Setting to `false` removes the attribute
     with the same key if it exists.
     
     - parameter attributeKey: the attribute key
     - parameter attributeValue: the attribute value
     
     - returns: this element
     */
    @discardableResult
    @inline(__always)
    open func attr(_ attributeKey: [UInt8], _ attributeValue: Bool) throws -> Element {
        try ensureAttributes().put(attributeKeyForWrite(attributeKey), attributeValue)
        markSourceDirty()
        return self
    }
    
    /**
     Set a boolean attribute value on this element. Setting to `true` sets the attribute value to "" and
     marks the attribute as boolean so no value is written out. Setting to `false` removes the attribute
     with the same key if it exists.
     
     - parameter attributeKey: the attribute key
     - parameter attributeValue: the attribute value
     
     - returns: this element
     */
    @discardableResult
    @inline(__always)
    open func attr(_ attributeKey: String, _ attributeValue: Bool) throws -> Element {
        let key = UTF8Arrays.attributeLookup[attributeKey] ?? attributeKey.utf8Array
        return try attr(key, attributeValue)
    }
    
    /**
     Get this element's HTML5 custom data attributes. Each attribute in the element that has a key
     starting with "data-" is included the dataset.
     
     E.g., the element `<div data-package="SwiftSoup" data-language="Java" class="group">...` has the dataset
     `package=SwiftSoup, language=java`.
     
     This map is a filtered view of the element's attribute map. Changes to one map (add, remove, update) are reflected
     in the other map.
     
     You can find elements that have data attributes using the `[^data-]` attribute key prefix selector.
     
     - returns: a map of `key=value` custom data attributes.
     */
    @inline(__always)
    open func dataset() -> Dictionary<String, String> {
        return ensureAttributes().dataset()
    }
    
    @inline(__always)
    open override func parent() -> Element? {
        return parentNode as? Element
    }
    
    /**
     Get this element's parent and ancestors, up to the document root.
     - returns: this element's stack of parents, closest first.
     */
    @inline(__always)
    open func parents() -> Elements {
        let parents: Elements = Elements()
        Element.accumulateParents(self, parents)
        return parents
    }
    
    @inline(__always)
    private static func accumulateParents(_ el: Element, _ parents: Elements) {
        var current = el.parent()
        while let parent = current, parent.tagNameUTF8() != Element.rootString {
            parents.add(parent)
            current = parent.parent()
        }
    }
    
    /**
     Get a child element of this element, by its 0-based index number.
     
     Note that an element can have both mixed Nodes and Elements as children. This method inspects
     a filtered list of children that are elements, and the index is based on that filtered list.
     
     - parameter index: the index number of the element to retrieve
     - returns: the child element
     - seealso: ``Node/childNode(_:)``
     - warning: Crashes if the index is out of bounds!
     */
    @inline(__always)
    open func child(_ index: Int) -> Element {
        let elementType = type(of: self)
        if index >= 0,
           elementType == Element.self || elementType == Document.self || elementType == FormElement.self {
            // Built-in children() views filter this storage without callbacks.
            // Stop at the requested element instead of materializing every child.
            var remaining = index
            for node in childNodes {
                if let element = node as? Element {
                    if remaining == 0 { return element }
                    remaining -= 1
                }
            }
        }
        // Preserve custom children()/get() projections and out-of-bounds behavior.
        return children().get(index)
    }
    
    /**
     Get this element's child elements.
     
     This is effectively a filter on `childNodes` to get Element nodes.
     
     - returns: child elements. If this element has no children, returns an
       empty list.
     */
    @inline(__always)
    open func children() -> Elements {
        // create on the fly rather than maintaining two lists. if gets slow, memoize, and mark dirty on change
        return Elements(childNodes.lazy.compactMap { $0 as? Element })
    }
    
    /**
     Get this element's child text nodes. The list is unmodifiable but the text nodes may be manipulated.
     
     This is effectively a filter on `childNodes` to get Text nodes.
     
     For example, with the input HTML: `<p>One <span>Two</span> Three <br> Four</p>` with the `p` element selected:
     * `p.text()` = `"One Two Three Four"`
     * `p.ownText()` = `"One Three Four"`
     * `p.children()` = `Elements[<span>, <br>]`
     * `p.childNodes()` = `List<Node>["One ", <span>, " Three ", <br>, " Four"]`
     * `p.textNodes()` = `List<TextNode>["One ", " Three ", " Four"]`
     
     - returns: child text nodes. If this element has no text nodes, returns an
       empty list.
     */
    @inline(__always)
    open func textNodes() -> Array<TextNode> {
        return childNodes.compactMap { $0 as? TextNode }
    }
    
    /**
     Get this element's child data nodes. The list is unmodifiable but the data nodes may be manipulated.
     
     This is effectively a filter on `childNodes` to get Data nodes.
     
     - returns: child data nodes. If this element has no data nodes, returns an
       empty list.
     - seealso: ``data()``
     */
    @inline(__always)
    open func dataNodes() -> Array<DataNode> {
        return childNodes.compactMap { $0 as? DataNode }
    }
    
    /**
     Find elements that match the ``CssSelector`` CSS query, with this element as the starting context. Matched elements
     may include this element, or any of its children.
     
     This method is generally more powerful to use than the DOM-type `getElementBy*` methods, because
     multiple filters can be combined, e.g.:
     
     * `el.select("a[href]")` - finds links (`a` tags with `href` attributes)
     * `el.select("a[href*=example.com]")` - finds links pointing to example.com (loosely)
     
     See the query syntax documentation in ``CssSelector``.
     
     - parameter cssQuery: a ``CssSelector`` CSS-like query
     - returns: elements that match the query (empty if none match)
     - throws ``Exception`` with ``ExceptionType/SelectorParseException`` (unchecked) on an invalid CSS query.
     */
    @inline(__always)
    public func select(_ cssQuery: String)throws->Elements {
        return try CssSelector.select(cssQuery, self)
    }
    
    /**
     Find elements that match the ``Evaluator`` with a ``CssSelector`` query, with this element as the starting context.
     Matched elements may include this element, or any of its children.
     
     This method is more efficient for repeated queries since it avoids repeated query parsing.
     
     - parameter evaluator: a ``Evaluator`` to use for the query
     - returns: elements that match the query (empty if none match)
     - seealso: ``QueryParser``
     */
    @inline(__always)
    public func select(_ evaluator: Evaluator)throws->Elements {
        return try CssSelector.select(evaluator, self)
    }
    
    /**
     Check if this element matches the given ``CssSelector`` CSS query.
     - parameter cssQuery: a ``CssSelector`` CSS query
     - returns: if this element matches the query
     */
    @inline(__always)
    public func iS(_ cssQuery: String)throws->Bool {
        return try iS(QueryParser.parse(cssQuery))
    }
    
    /**
     Check if this element matches the given ``Evaluator``.
     - parameter evaluator: a query evaluator
     - returns: if this element matches the query
     - seealso: ``QueryParser``
     */
    @inline(__always)
    public func iS(_ evaluator: Evaluator)throws->Bool {
        if let document = ownerDocument() {
            return try evaluator.matches(document, self)
        }
        // Standalone elements, clones and removed subtrees still have a valid
        // selector context. Use their topmost element for structural predicates.
        var root: Element = self
        while let parent = root.parent() { root = parent }
        return try evaluator.matches(root, self)
    }
    
    /**
     Add a node child node to this element.
     
     - parameter child: node to add.
     - returns: this element, so that you can add more child nodes or elements.
     */
    @discardableResult
    @inline(__always)
    public func appendChild(_ child: Node) throws -> Element {
        // was - Node#addChildren(child). short-circuits an array create and a loop.
        let isBulkBuilding = isInBulkBuild()
        if isBulkBuilding, child._parentNode == nil && child._detachedParentNode == nil {
            // Fast path for parser-owned nodes during bulk build.
            child.setParentNodeBulk(self)
        } else {
            try reparentChildOwned(child)
        }
        childNodes.append(child)
        child.setSiblingIndex(childNodes.count - 1)
        if !isBulkBuilding {
            child.markSourceDirty()
            markSourceDirty()
            bumpTextMutationVersion()
        }
        return self
    }
    
    /**
     Add a node to the start of this element's children.
     
     - parameter child: node to add.
     - returns: this element, so that you can add more child nodes or elements.
     */
    @discardableResult
    @inline(__always)
    public func prependChild(_ child: Node)throws->Element {
        try addChildren(0, child)
        return self
    }
    
    /**
     Inserts the given child nodes into this element at the specified index. Current nodes will be shifted to the
     right. The inserted nodes will be moved from their current parent. To prevent moving, copy the nodes first.
     
     - parameter index: 0-based index to insert children at. Specify `0` to insert at the start, `-1` at the
       end
     - parameter children: child nodes to insert
     - returns: this element, for chaining.
     */
    @discardableResult
    @inline(__always)
    public func insertChildren(_ index: Int, _ children: Array<Node>)throws->Element {
        //Validate.notNull(children, "Children collection to be inserted must not be null.")
        var index = index
        let currentSize: Int = childNodeSize()
        if (index < 0) { index += currentSize + 1} // roll around
        try Validate.isTrue(val: index >= 0 && index <= currentSize, msg: "Insert position out of bounds.")
        
        try addChildren(index, children)
        return self
    }
    
    /**
     Create a new element by tag name, and add it as the last child.
     
     - parameter tagName: the name of the tag (e.g. `div`).
     - returns: the new element, to allow you to add content to it, e.g.:
       `parent.appendElement("h1").attr("id", "header").text("Welcome")`
     */
    @discardableResult
    @inline(__always)
    public func appendElement(_ tagName: String) throws -> Element {
        return try appendElement(tagName.utf8Array)
    }
    
    @discardableResult
    @inline(__always)
    internal func appendElement(_ tagName: [UInt8]) throws -> Element {
        let child: Element = Element(try Tag.valueOf(tagName), getBaseUriUTF8())
        child.usesXMLAttributeNames = usesXMLAttributeNames || physicalOwnerDocument()?.parsedAsXml == true
        try appendChild(child)
        return child
    }
    
    /**
     Create a new element by tag name, and add it as the first child.
     
     - parameter tagName: the name of the tag (e.g. `div`).
     - returns: the new element, to allow you to add content to it, e.g.:
       `parent.prependElement("h1").attr("id", "header").text("Welcome")`
     */
    @discardableResult
    @inline(__always)
    public func prependElement(_ tagName: String) throws -> Element {
        return try prependElement(tagName.utf8Array)
    }
    
    @discardableResult
    @inline(__always)
    internal func prependElement(_ tagName: [UInt8]) throws -> Element {
        let child: Element = Element(try Tag.valueOf(tagName), getBaseUriUTF8())
        child.usesXMLAttributeNames = usesXMLAttributeNames || physicalOwnerDocument()?.parsedAsXml == true
        try prependChild(child)
        return child
    }
    
    /**
     Create and append a new TextNode to this element.
     
     - parameter text: the unencoded text to add
     - returns: this element
     */
    @discardableResult
    @inline(__always)
    public func appendText(_ text: String) throws -> Element {
        let node: TextNode = TextNode(text.utf8Array, getBaseUriUTF8())
        try appendChild(node)
        return self
    }
    
    /**
     Create and prepend a new TextNode to this element.
     
     - parameter text: the unencoded text to add
     - returns: this element
     */
    @discardableResult
    public func prependText(_ text: String) throws -> Element {
        let node: TextNode = TextNode(text.utf8Array, getBaseUriUTF8())
        try prependChild(node)
        return self
    }
    
    /**
     Add inner HTML to this element. The supplied HTML will be parsed, and each node appended to the end of the children.
     - parameter html: HTML to add inside this element, after the existing HTML
     - returns: this element
     - seealso: ``html(_:)-(String)``
     */
    @discardableResult
    @inline(__always)
    public func append(_ html: String) throws -> Element {
        let nodes: Array<Node> = try Parser.parseMutationFragment(html.utf8Array, self, getBaseUriUTF8())
        try addChildren(nodes)
        return self
    }
    
    /**
     Add inner HTML into this element. The supplied HTML will be parsed, and each node prepended to the start of the element's children.
     - parameter html: HTML to add inside this element, before the existing HTML
     - returns: this element
     - seealso: ``html(_:)-(String)``
     */
    @discardableResult
    @inline(__always)
    public func prepend(_ html: String)throws->Element {
        let nodes: Array<Node> = try Parser.parseMutationFragment(html.utf8Array, self, getBaseUriUTF8())
        try addChildren(0, nodes)
        return self
    }
    
    /**
     Insert the specified HTML into the DOM before this element (as a preceding sibling).
     
     - parameter html: HTML to add before this element
     - returns: this element, for chaining
     - seealso: ``after(_:)-(String)``
     */
    @discardableResult
    @inline(__always)
    open override func before(_ html: String)throws->Element {
        return try super.before(html) as! Element
    }
    
    /**
     Insert the specified node into the DOM before this node (as a preceding sibling).
     - parameter node: to add before this element
     - returns: this Element, for chaining
     - seealso: ``after(_:)-(Node)``
     */
    @discardableResult
    @inline(__always)
    open override func before(_ node: Node)throws->Element {
        return try super.before(node) as! Element
    }
    
    /**
     Insert the specified HTML into the DOM after this element (as a following sibling).
     
     - parameter html: HTML to add after this element
     - returns: this element, for chaining
     - seealso: ``before(_:)-(String)``
     */
    @discardableResult
    @inline(__always)
    open override func after(_ html: String) throws -> Element {
        return try super.after(html) as! Element
    }
    
    /**
     Insert the specified node into the DOM after this node (as a following sibling).
     - parameter node: to add after this element
     - returns: this element, for chaining
     - seealso: ``before(_:)-(Node)``
     */
    @discardableResult
    @inline(__always)
    open override func after(_ node: Node) throws -> Element {
        return try super.after(node) as! Element
    }
    
    /**
     Remove all of the element's child nodes. Any attributes are left as-is.
     - returns: this element
     */
    @discardableResult
    @inline(__always)
    public func empty() -> Element {
        guard !childNodes.isEmpty else { return self }
        let oldSourceBuffer = documentBeforeDetachment()?.sourceBuffer
        markQueryIndexesDirty()
        // Retained children remain valid independent subtrees, not phantom
        // members of this element with obsolete sibling positions.
        for child in childNodes {
            if let oldSourceBuffer {
                child.preserveSourceBuffer(oldSourceBuffer)
            }
            child.parentNode = nil
        }
        childNodes.removeAll()
        bumpTextMutationVersion()
        markSourceDirty()
        return self
    }
    
    /**
     Wrap the supplied HTML around this element.
     
     - parameter html: HTML to wrap around this element, e.g. `<div class="head"></div>`. The parsed fragment is subject to the parser's nesting limits.
     - returns: this element, for chaining.
     */
    @discardableResult
    @inline(__always)
    open override func wrap(_ html: String) throws -> Element {
        // Node.wrap returns nil for non-element markup without changing the
        // tree. Preserve that no-op while keeping Element's chainable return.
        _ = try super.wrap(html)
        return self
    }
    
    /**
     Get a CSS selector that will uniquely select this element.
     
     If the element has a unique ID in its tree, returns #id;
     otherwise returns the parent (if any) CSS selector, followed by `>`,
     followed by a unique selector for the element (tag.class.class:nth-child(n)).
     
     - returns: the CSS Path that can be used to retrieve the element in a selector.
     */
    public func cssSelector() throws -> String {
        var segments: [String] = []
        var cachedRoot: Element?
        var current: Element = self
        while true {
            let elementId = current.id()
            if !elementId.isEmpty {
                let root: Element
                if let cachedRoot {
                    root = cachedRoot
                } else {
                    var top = current
                    while let parent = top.parent() { top = parent }
                    cachedRoot = top
                    root = top
                }
                if root.isIdQueryIndexDirty || root.normalizedIdIndex == nil {
                    root.rebuildQueryIndexesForAllIds()
                    root.isIdQueryIndexDirty = false
                }
                let key = ByteSlice.fromArray(elementId.utf8Array)
                if let indexedMatches = root.normalizedIdIndex?[key] {
                    var onlyMatch: Element?
                    var isUnique = true
                    for weakMatch in indexedMatches {
                        guard let match = weakMatch.value else { continue }
                        if onlyMatch == nil {
                            onlyMatch = match
                        } else {
                            isUnique = false
                            break
                        }
                    }
                    if isUnique, onlyMatch === current {
                        let idSelector = "#" + Element.cssEscapeIdentifier(elementId)
                        if segments.isEmpty { return idSelector }
                        segments.append(idSelector)
                        break
                    }
                }
            }

            // Escape each name while retaining ns|tag syntax for namespaces.
            // A literal dot in a tag must not become a class selector.
            let tagName = current.tagName()
            let nameParts = tagName.components(separatedBy: ":")
            var selector = nameParts.allSatisfy { !$0.isEmpty }
                ? nameParts.map(Element.cssEscapeIdentifier).joined(separator: "|")
                : Element.cssEscapeIdentifier(tagName)
            let cl = try current.classNames()
            let classes: String = cl.map(Element.cssEscapeIdentifier).joined(separator: ".")
            if !classes.isEmpty {
                selector.append(".")
                selector.append(classes)
            }

            let container = current.parent()
            guard let parent = container, !(parent is Document) else {
                let scope = container ?? current
                if try scope.select(selector).count > 1 {
                    // A detached or XML root may have the same tag as a descendant.
                    if scope === current {
                        if segments.isEmpty { return ":root" }
                        segments.append(":root")
                        break
                    }
                    // XML fragments can have more than one top-level element.
                    let index = try current.elementSiblingIndex()
                    let rootSelector = index == 0 ? ":root" : ":root ~ *:eq(\(index))"
                    if segments.isEmpty { return rootSelector }
                    segments.append(rootSelector)
                    break
                }
                if segments.isEmpty { return selector }
                segments.append(selector)
                break
            }

            selector = " > " + selector
            if try hasDuplicateDirectChildMatch(parent: parent, current: current, tagName: tagName, classes: cl, fallbackSelector: selector) {
                selector.append(":nth-child(\(try current.elementSiblingIndex() + 1))")
            }
            segments.append(selector)
            current = parent
        }
        return segments.reversed().joined()
    }

    private func hasDuplicateDirectChildMatch(
        parent: Element,
        current: Element,
        tagName: String,
        classes: OrderedSet<String>,
        fallbackSelector: String
    ) throws -> Bool {
        let parentType = type(of: parent)
        guard parentType == Element.self || parentType == FormElement.self || parentType == Document.self else {
            return try parent.select(fallbackSelector).count > 1
        }
        guard !tagName.utf8.contains(0) else {
            return try parent.select(fallbackSelector).count > 1
        }
        for cls in classes where cls.isEmpty || cls.utf8.contains(0) {
            return try parent.select(fallbackSelector).count > 1
        }
        let targetTagNormal = current.tagNameNormalUTF8()
        for child in parent.childNodes {
            guard let sibling = child as? Element, sibling !== current else { continue }
            guard sibling.tagNameNormalUTF8() == targetTagNormal else { continue }
            if classes.isEmpty {
                return true
            }
            var allMatched = true
            for cls in classes {
                if !sibling.hasClass(cls) {
                    allMatched = false
                    break
                }
            }
            if allMatched {
                return true
            }
        }
        return false
    }

    private static func cssEscapeIdentifier(_ identifier: String) -> String {
        var escaped = ""
        escaped.reserveCapacity(identifier.utf8.count)

        let scalars = identifier.unicodeScalars
        let isLoneHyphen = identifier == "-"
        for (offset, scalar) in scalars.enumerated() {
            let value = scalar.value
            if value == 0 {
                // CSS cannot represent U+0000 in an identifier.
                escaped.unicodeScalars.append("\u{FFFD}")
            } else if value <= 0x20 || value == 0x7F ||
                        ((0x30...0x39).contains(value) &&
                         (offset == 0 || (offset == 1 && scalars.first == "-"))) {
                // Hex-escape controls and leading digits. Also encode spaces so
                // query trimming cannot remove a trailing escaped literal space.
                escaped.append("\\")
                escaped.append(String(value, radix: 16))
                escaped.append(" ")
            } else if value >= 0x80 || value == 0x5F ||
                        (value == 0x2D && !isLoneHyphen) ||
                        (0x30...0x39).contains(value) ||
                        (0x41...0x5A).contains(value) || (0x61...0x7A).contains(value) {
                escaped.unicodeScalars.append(scalar)
            } else {
                escaped.append("\\")
                escaped.unicodeScalars.append(scalar)
            }
        }

        return escaped
    }
    
    /**
     Get sibling elements. If the element has no sibling elements, returns an empty list. An element is not a sibling
     of itself, so will not be included in the returned list.
     - returns: sibling elements
     */
    public func siblingElements() -> Elements {
        guard parentNode?.indexOfChild(self) != nil else { return Elements() }
        
        let elements: Array<Element>? = parent()?.children().array()
        let siblings: Elements = Elements()
        if let elements = elements {
            for el: Element in elements {
                if (el != self) {
                    siblings.add(el)
                }
            }
        }
        return siblings
    }
    
    /**
     Gets the next sibling element of this element. E.g., if a `div` contains two `p`s,
     the `nextElementSibling` of the first `p` is the second `p`.
     
     This is similar to ``Node/nextSibling()``, but specifically finds only Elements.
     
     - returns: the next element, or `nil` if there is no next element
     - seealso: ``previousElementSibling()``
     */
    public func nextElementSibling() throws -> Element? {
        return try adjacentElementSibling(forward: true)
    }

    /**
     Gets the previous element sibling of this element.
     - returns: the previous element, or `nil` if there is no previous element
     - seealso: ``nextElementSibling()``
     */
    public func previousElementSibling() throws -> Element? {
        return try adjacentElementSibling(forward: false)
    }

    private func adjacentElementSibling(forward: Bool) throws -> Element? {
        guard parentNode != nil else { return nil }
        let parent = parent()
        try Validate.notNull(obj: parent)
        let step = forward ? 1 : -1
        let parentType = type(of: parent!)
        if parentType != Element.self && parentType != Document.self && parentType != FormElement.self {
            // Custom subclasses can override children(); preserve that view.
            let siblings = parent!.children().array()
            let index = try Element.indexInList(self, siblings)
            try Validate.notNull(obj: index)
            let adjacent = index! + step
            return adjacent >= 0 && adjacent < siblings.count ? siblings[adjacent] : nil
        }

        let nodes = parent!.childNodes
        var index = try indexInSiblingNodes(nodes) + step
        while index >= 0 && index < nodes.count {
            if let element = nodes[index] as? Element { return element }
            index += step
        }
        return nil
    }

    private func indexInSiblingNodes(_ nodes: [Node]) throws -> Int {
        let index = siblingIndex
        if index >= 0, index < nodes.count, nodes[index] === self {
            return index
        }
        // setSiblingIndex is public; preserve lookup behavior for a stale index.
        let found = nodes.firstIndex { $0 === self }
        try Validate.notNull(obj: found)
        return found!
    }

    /**
     Gets the first element sibling of this element.
     - returns: the first sibling that is an element (aka the parent's first element child)
     */
    public func firstElementSibling() -> Element? {
        // todo: should firstSibling() exclude this?
        let parent = parent()
        if let parent {
            let parentType = type(of: parent)
            if parentType == Element.self || parentType == Document.self || parentType == FormElement.self {
                // An override can project a different parent without a stored link.
                if parent === parentNode && parent.indexOfChild(self) == nil { return nil }
                var endpoint: Element?
                for node in parent.childNodes {
                    if let element = node as? Element {
                        if let endpoint { return endpoint }
                        endpoint = element
                    }
                }
                return nil // Preserve the existing nil result for fewer than two elements.
            }
        }
        let siblings: Array<Element>? = parent?.children().array()
        return (siblings != nil && siblings!.count > 1) ? siblings![0] : nil
    }
    
    /**
     Get the list index of this element in its element sibling list. I.e. if this is the first element
     sibling, returns 0.
     
     - returns: position in element sibling list
     */
    public func elementSiblingIndex()throws->Int {
        if (parent() == nil) {return 0}
        let parent = parent()
        if let parent {
            let parentType = type(of: parent)
            if parentType == Element.self || parentType == Document.self || parentType == FormElement.self {
                // Built-in parents expose childNodes in order. Count elements without
                // allocating the complete filtered list or trusting siblingIndex.
                var index = 0
                for node in parent.childNodes {
                    if let element = node as? Element {
                        if element === self { return index }
                        index += 1
                    }
                }
                return 0
            }
        }
        // Preserve custom parent()/children()/array() views, including a nil
        // second parent() result and its original validation error.
        let x = try Element.indexInList(self, parent?.children().array())
        return x == nil ? 0 : x!
    }
    
    /**
     Gets the last element sibling of this element
     - returns: the last sibling that is an element (aka the parent's last element child)
     */
    @inline(__always)
    public func lastElementSibling() -> Element? {
        let parent = parent()
        if let parent {
            let parentType = type(of: parent)
            if parentType == Element.self || parentType == Document.self || parentType == FormElement.self {
                // An override can project a different parent without a stored link.
                if parent === parentNode && parent.indexOfChild(self) == nil { return nil }
                var endpoint: Element?
                for node in parent.childNodes.reversed() {
                    if let element = node as? Element {
                        if let endpoint { return endpoint }
                        endpoint = element
                    }
                }
                return nil // Preserve the existing nil result for fewer than two elements.
            }
        }
        let siblings: Array<Element>? = parent?.children().array()
        return (siblings != nil && siblings!.count > 1) ? siblings![siblings!.count - 1] : nil
    }
    
    private static func indexInList(_ search: Element, _ elements: Array<Element>?)throws->Int? {
        try Validate.notNull(obj: elements)
        return elements?.firstIndex(of: search)
    }
    
    
    // MARK: DOM type methods

    /**
     Finds elements, including and recursively under this element, with the specified tag name.
     - parameter tagName: The tag name to search for (case insensitively).
     - returns: a matching unmodifiable list of elements. Will be empty if this element and none of its children match.
     */
    @inline(__always)
    public func getElementsByTag(_ tagName: String) throws -> Elements {
        if let lookup = UTF8Arrays.tagLookup[tagName] {
            return try getElementsByTagNormalized(lookup)
        }
        let tagBytes = tagName.utf8Array
        if Attributes.containsAsciiUppercase(tagBytes) {
            let lowered = tagName.lowercased()
            if let lookup = UTF8Arrays.tagLookup[lowered] {
                return try getElementsByTagNormalized(lookup)
            }
        }
        return try getElementsByTag(tagBytes)
    }
    
    /**
     Finds elements, including and recursively under this element, with the specified tag name.
     - parameter tagName: The tag name to search for (case insensitively).
     - returns: a matching unmodifiable list of elements. Will be empty if this element and none of its children match.
     */
    @inline(__always)
    public func getElementsByTag(_ tagName: [UInt8]) throws -> Elements {
        try Validate.notEmpty(string: tagName)
        let trimmed = tagName.trim()
        if trimmed.isEmpty {
            return Elements()
        }
        let trimmedSlice = ByteSlice.fromArray(trimmed)
        let key = Attributes.containsAsciiUppercase(trimmed) ? trimmedSlice.lowercased() : trimmedSlice
        let weakElements = tagQueryIndexForKey(key)
        return Elements(weakElements.compactMap { $0.value })
    }

    /**
     Finds elements by a normalized (trimmed, lowercase) tag name.
     - parameter normalizedTagName: The already-normalized tag name.
     - returns: a matching unmodifiable list of elements.
     */
    @inline(__always)
    public func getElementsByTagNormalized(_ normalizedTagName: [UInt8]) throws -> Elements {
        try Validate.notEmpty(string: normalizedTagName)
        let needsTrim = (normalizedTagName.first?.isWhitespace ?? false) || (normalizedTagName.last?.isWhitespace ?? false)
        let keySlice = ByteSlice.fromArray(normalizedTagName)
        let key = needsTrim ? keySlice.trim() : keySlice
        if key.isEmpty {
            return Elements()
        }
        let weakElements = tagQueryIndexForKey(key)
        return Elements(weakElements.compactMap { $0.value })
    }
    
    /**
     Find elements by ID, including or under this element.
     
     - parameter id: The ID to search for.
     - returns: Elements matching the ID, empty if none.
     */
    @usableFromInline
    func getElementsById(_ id: [UInt8]) -> Elements {
        // The parser has already removed selector syntax. Whitespace decoded
        // from an escape is part of the ID, not query padding.
        let key = ByteSlice.fromArray(id)
        if key.isEmpty {
            return Elements()
        }
        if isIdQueryIndexDirty || normalizedIdIndex == nil {
            rebuildQueryIndexesForAllIds()
            isIdQueryIndexDirty = false
        }
        
        let results = normalizedIdIndex?[key]?.compactMap { $0.value } ?? []
        return Elements(results)
    }
    
    /**
     Find an element by ID, including or under this element.
     
     Note that this finds the first matching ID, starting with this element. If you search down from a different
     starting point, it is possible to find a different element by ID. For unique element by ID within a Document,
     use ``Element/getElementById(_:)`` on a ``Document``.
     - parameter id: The ID to search for.
     - returns: The first matching element by ID, starting with this element, or `nil` if none found.
     */
    @inline(__always)
    public func getElementById(_ id: String) throws -> Element? {
        let idBytes = id.utf8Array
        try Validate.notEmpty(string: idBytes)
        // This API accepts a literal ID, not a CSS query: whitespace is significant.
        let key = ByteSlice.fromArray(idBytes)
        if isIdQueryIndexDirty || normalizedIdIndex == nil {
            rebuildQueryIndexesForAllIds()
            isIdQueryIndexDirty = false
        }
        
        if let weakElements = normalizedIdIndex?[key] {
            for weak in weakElements {
                if let element = weak.value {
                    return element
                }
            }
        }
        return nil
    }
    
    /**
     * Find elements that have this class, including or under this element. Case insensitive.
     *
     * Elements can have multiple classes (e.g. `<div class="header round first">`. This method
     * checks each class, so you can find the above with `el.getElementsByClass("header")`.
     *
     * - parameter className: the name of the class to search for.
     * - returns: elements with the supplied class name, empty if none
     * - seealso: ``hasClass(_:)-(String)``, ``classNames()``
     */
    @inline(__always)
    public func getElementsByClass(_ className: String) throws -> Elements {
        DebugTrace.log("Element.getElementsByClass: \(className)")
        let key = className.utf8Array
        if isClassQueryIndexDirty || normalizedClassNameIndex == nil {
            DebugTrace.log("Element.getElementsByClass: rebuilding class index")
            rebuildQueryIndexesForAllClasses()
            isClassQueryIndexDirty = false
        }
        let keySlice = ByteSlice.fromArray(key)
        let normalizedKey = Attributes.containsAsciiUppercase(key) ? keySlice.lowercased() : keySlice
        let results = normalizedClassNameIndex?[normalizedKey]?.compactMap { $0.value } ?? []
        return Elements(results)
    }

    @inline(__always)
    @usableFromInline
    internal func getElementsByClassNormalizedBytes(_ normalizedClassName: [UInt8]) -> Elements {
        if normalizedClassName.isEmpty {
            return Elements()
        }
        if isClassQueryIndexDirty || normalizedClassNameIndex == nil {
            rebuildQueryIndexesForAllClasses()
            isClassQueryIndexDirty = false
        }
        let normalizedSlice = ByteSlice.fromArray(normalizedClassName)
        let results = normalizedClassNameIndex?[normalizedSlice]?.compactMap { $0.value } ?? []
        return Elements(results)
    }

    /// Selects the smallest non-empty indexed bucket across `normalizedClasses`.
    /// Returns `(Elements(), -1)` immediately if any class has zero matches, so
    /// compound class selectors like `.common.rare` avoid scanning the large bucket.
    @usableFromInline
    internal func smallestClassBucketNormalizedBytes(_ normalizedClasses: [[UInt8]]) -> (Elements, Int) {
        if normalizedClasses.isEmpty {
            return (Elements(), -1)
        }
        for name in normalizedClasses where name.isEmpty {
            return (Elements(), -1)
        }
        if isClassQueryIndexDirty || normalizedClassNameIndex == nil {
            rebuildQueryIndexesForAllClasses()
            isClassQueryIndexDirty = false
        }
        guard let index = normalizedClassNameIndex else {
            return (Elements(), -1)
        }
        var bestIdx = -1
        var bestCount = Int.max
        var bestRefs: [Weak<Element>]? = nil
        for (idx, name) in normalizedClasses.enumerated() {
            guard let refs = index[ByteSlice.fromArray(name)], !refs.isEmpty else {
                return (Elements(), -1)
            }
            if refs.count < bestCount {
                bestCount = refs.count
                bestIdx = idx
                bestRefs = refs
                if bestCount == 1 {
                    break
                }
            }
        }
        guard bestIdx >= 0, let refs = bestRefs else {
            return (Elements(), -1)
        }
        return (Elements(refs.compactMap { $0.value }), bestIdx)
    }

    /// Checks whether this element has all normalized (ASCII-lowercased) class
    /// names by tokenizing the element's `class` attribute once into a set.
    @usableFromInline
    internal func hasAllNormalizedClasses(_ normalizedClasses: [[UInt8]], skipping skipIndex: Int) -> Bool {
        guard let attributes else { return false }
        let classSlice: ByteSlice
        do {
            classSlice = try attributes.getIgnoreCaseSlice(key: Element.classString)
        } catch {
            return false
        }
        guard !classSlice.isEmpty else { return false }
        var tokenSet = Set<ByteSlice>()
        var idx = 0
        let count = classSlice.count
        while idx < count {
            while idx < count && StringUtil.isAsciiWhitespaceByte(classSlice[idx]) {
                idx &+= 1
            }
            let start = idx
            while idx < count && !StringUtil.isAsciiWhitespaceByte(classSlice[idx]) {
                idx &+= 1
            }
            if idx > start {
                let slice = classSlice[start..<idx]
                let normalized = Attributes.containsAsciiUppercase(slice) ? slice.lowercased() : slice
                tokenSet.insert(normalized)
            }
        }
        for (i, className) in normalizedClasses.enumerated() {
            if i == skipIndex { continue }
            if !tokenSet.contains(ByteSlice.fromArray(className)) {
                return false
            }
        }
        return true
    }
    
    /**
     Find elements that have a named attribute set. Case insensitive.
     
     - parameter key: name of the attribute, e.g. `href`
     - returns: elements that have this attribute, empty if none
     */
    @inline(__always)
    public func getElementsByAttribute(_ key: String) throws -> Elements {
        try Validate.notEmpty(string: key.utf8Array)
        let keyBytes = key.utf8Array
        @inline(__always)
        func hasAbsPrefix(_ bytes: [UInt8]) -> Bool {
            if bytes.count < UTF8Arrays.absPrefix.count { return false }
            @inline(__always)
            func lowerAscii(_ b: UInt8) -> UInt8 {
                return (b >= 65 && b <= 90) ? b &+ 32 : b
            }
            return lowerAscii(bytes[0]) == UTF8Arrays.absPrefix[0] &&
                lowerAscii(bytes[1]) == UTF8Arrays.absPrefix[1] &&
                lowerAscii(bytes[2]) == UTF8Arrays.absPrefix[2] &&
                bytes[3] == UTF8Arrays.absPrefix[3]
        }
        let needsTrim = (keyBytes.first?.isWhitespace ?? false) || (keyBytes.last?.isWhitespace ?? false)
        let keyForPrefix = needsTrim ? keyBytes.trim() : keyBytes
        if hasAbsPrefix(keyForPrefix) {
            return try Collector.collect(Evaluator.Attribute(key), self)
        }
        let keySlice = ByteSlice.fromArray(keyBytes)
        let trimmedSlice = needsTrim ? keySlice.trim() : keySlice
        let normalizedKey = Attributes.containsAsciiUppercase(trimmedSlice) ? trimmedSlice.lowercased() : trimmedSlice
        if isAttributeQueryIndexDirty || normalizedAttributeNameIndex == nil {
            rebuildQueryIndexesForAllAttributes()
            isAttributeQueryIndexDirty = false
        }
        
        let results = normalizedAttributeNameIndex?[normalizedKey]?.compactMap { $0.value } ?? []
        return Elements(results)
    }

    /**
     Find elements that have a named attribute set with a normalized (trimmed, lowercase) key.
     - parameter normalizedKey: The already-normalized attribute key.
     - returns: elements that have this attribute, empty if none
     */
    @inline(__always)
    public func getElementsByAttributeNormalized(_ normalizedKey: [UInt8]) -> Elements {
        let needsTrim = (normalizedKey.first?.isWhitespace ?? false) || (normalizedKey.last?.isWhitespace ?? false)
        let key = needsTrim ? normalizedKey.trim() : normalizedKey
        if key.isEmpty {
            return Elements()
        }
        if key.starts(with: UTF8Arrays.absPrefix) {
            // abs: attributes are computed from the base URI; the physical
            // attribute-name index cannot determine whether they exist.
            let elements = Elements()
            traverseElementsDepthFirst { element in
                if element.hasAttr(key) { elements.add(element) }
            }
            return elements
        }
        if isAttributeQueryIndexDirty || normalizedAttributeNameIndex == nil {
            rebuildQueryIndexesForAllAttributes()
            isAttributeQueryIndexDirty = false
        }
        let keySlice = ByteSlice.fromArray(key)
        let results = normalizedAttributeNameIndex?[keySlice]?.compactMap { $0.value } ?? []
        return Elements(results)
    }
    
    /**
     Find elements that have an attribute name starting with the supplied prefix. Use `data-` to find elements
     that have HTML5 datasets.
     - parameter keyPrefix: name prefix of the attribute e.g. `data-`
     - returns: elements that have attribute names that start with with the prefix, empty if none.
     */
    @inline(__always)
    public func getElementsByAttributeStarting(_ keyPrefix: String) throws -> Elements {
        try Validate.notEmpty(string: keyPrefix.utf8Array)
        let keyPrefix = keyPrefix.trim()
        return try Collector.collect(Evaluator.AttributeStarting(keyPrefix.utf8Array), self)
    }
    
    /**
     Find elements that have an attribute with the specific value. Case insensitive.
     
     - parameter key: name of the attribute
     - parameter value: value of the attribute
     - returns: elements that have this attribute with this value, empty if none
     */
    @inline(__always)
    public func getElementsByAttributeValue(_ key: String, _ value: String)throws->Elements {
        let keyBytes = key.utf8Array
        @inline(__always)
        func hasAbsPrefix(_ bytes: [UInt8]) -> Bool {
            if bytes.count < UTF8Arrays.absPrefix.count { return false }
            @inline(__always)
            func lowerAscii(_ b: UInt8) -> UInt8 {
                return (b >= 65 && b <= 90) ? b &+ 32 : b
            }
            return lowerAscii(bytes[0]) == UTF8Arrays.absPrefix[0] &&
                lowerAscii(bytes[1]) == UTF8Arrays.absPrefix[1] &&
                lowerAscii(bytes[2]) == UTF8Arrays.absPrefix[2] &&
                bytes[3] == UTF8Arrays.absPrefix[3]
        }
        let needsTrim = (keyBytes.first?.isWhitespace ?? false) || (keyBytes.last?.isWhitespace ?? false)
        if hasAbsPrefix(needsTrim ? keyBytes.trim() : keyBytes) {
            return try Collector.collect(Evaluator.AttributeWithValue(key, value), self)
        }
        let keySlice = ByteSlice.fromArray(keyBytes)
        let trimmedKeySlice = needsTrim ? keySlice.trim() : keySlice
        let normalizedKey = Attributes.containsAsciiUppercase(trimmedKeySlice) ? trimmedKeySlice.lowercased() : trimmedKeySlice
        let isHotKey = Element.isHotAttributeKey(normalizedKey)
        if Element.dynamicAttributeValueIndexMaxKeys > 0,
           !isHotKey {
            ensureDynamicAttributeValueIndexKey(normalizedKey)
        }
        if isHotKey || (dynamicAttributeValueIndexKeySet?.contains(normalizedKey) ?? false) {
            if isAttributeValueQueryIndexDirty || normalizedAttributeValueIndex == nil {
                rebuildQueryIndexesForHotAttributes()
                isAttributeValueQueryIndexDirty = false
            }
            let normalizedValue = StringUtil.lowercasedAttributeValue(ByteSlice.fromArray(value.utf8Array).trim())
            let results = normalizedAttributeValueIndex?[normalizedKey]?[normalizedValue]?.compactMap { $0.value } ?? []
            return Elements(results)
        }
        return try Collector.collect(Evaluator.AttributeWithValue(key, value), self)
    }

    @inline(__always)
    func getElementsByAttributeValueNormalized(
        _ keyBytes: [UInt8],
        _ valueBytes: [UInt8],
        _ key: String,
        _ value: String
    ) throws -> Elements {
        if keyBytes.starts(with: UTF8Arrays.absPrefix) {
            return try Collector.collect(Evaluator.AttributeWithValue(key, value), self)
        }
        let keySlice = ByteSlice.fromArray(keyBytes)
        let valueSlice = ByteSlice.fromArray(valueBytes)
        let isHotKey = Element.isHotAttributeKey(keySlice)
        if Element.dynamicAttributeValueIndexMaxKeys > 0,
           !isHotKey {
            ensureDynamicAttributeValueIndexKey(keySlice)
        }
        if isHotKey || (dynamicAttributeValueIndexKeySet?.contains(keySlice) ?? false) {
            if isAttributeValueQueryIndexDirty || normalizedAttributeValueIndex == nil {
                rebuildQueryIndexesForHotAttributes()
                isAttributeValueQueryIndexDirty = false
            }
            let results = normalizedAttributeValueIndex?[keySlice]?[valueSlice]?.compactMap { $0.value } ?? []
            return Elements(results)
        }
        return try Collector.collect(Evaluator.AttributeWithValue(key, value), self)
    }
    
    /**
     Find elements that either do not have this attribute, or have it with a different value. Case insensitive.
     
     - parameter key: name of the attribute
     - parameter value: value of the attribute
     - returns: elements that do not have a matching attribute
     */
    @inline(__always)
    public func getElementsByAttributeValueNot(_ key: String, _ value: String)throws->Elements {
        return try Collector.collect(Evaluator.AttributeWithValueNot(key, value), self)
    }
    
    /**
     Find elements that have attributes that start with the value prefix. Case insensitive.
     
     - parameter key: name of the attribute
     - parameter valuePrefix: start of attribute value
     - returns: elements that have attributes that start with the value prefix
     */
    @inline(__always)
    public func getElementsByAttributeValueStarting(_ key: String, _ valuePrefix: String)throws->Elements {
        return try Collector.collect(Evaluator.AttributeWithValueStarting(key, valuePrefix), self)
    }
    
    /**
     Find elements that have attributes that end with the value suffix. Case insensitive.
     
     - parameter key: name of the attribute
     - parameter valueSuffix: end of the attribute value
     - returns: elements that have attributes that end with the value suffix
     */
    @inline(__always)
    public func getElementsByAttributeValueEnding(_ key: String, _ valueSuffix: String)throws->Elements {
        return try Collector.collect(Evaluator.AttributeWithValueEnding(key, valueSuffix), self)
    }
    
    /**
     Find elements that have attributes whose value contains the match string. Case insensitive.
     
     - parameter key: name of the attribute
     - parameter match: substring of value to search for
     - returns: elements that have attributes containing this text
     */
    @inline(__always)
    public func getElementsByAttributeValueContaining(_ key: String, _ match: String)throws->Elements {
        return try Collector.collect(Evaluator.AttributeWithValueContaining(key, match), self)
    }
    
    /**
     Find elements that have attributes whose values match the supplied regular expression.
     - parameter key: name of the attribute
     - parameter pattern: compiled regular expression to match against attribute values
     - returns: elements that have attributes matching this regular expression
     */
    public func getElementsByAttributeValueMatching(_ key: String, _ pattern: Pattern)throws->Elements {
        return try Collector.collect(Evaluator.AttributeWithValueMatching(key, pattern), self)
        
    }
    
    /**
     Find elements that have attributes whose values match the supplied regular expression.
     - parameter key: name of the attribute
     - parameter regex: regular expression to match against attribute values. You can use [embedded flags](https://developer.apple.com/documentation/foundation/nsregularexpression#Flag-Options) (such as `(?i)` and `(?m)`) to control regex options.
     - returns: elements that have attributes matching this regular expression
     */
    public func getElementsByAttributeValueMatching(_ key: String, _ regex: String)throws->Elements {
        var pattern: Pattern
        do {
            pattern = Pattern.compile(regex)
            try pattern.validate()
        } catch {
            throw Exception.Error(type: ExceptionType.IllegalArgumentException, Message: "Pattern syntax error: \(regex)")
        }
        return try getElementsByAttributeValueMatching(key, pattern)
    }
    
    /**
     Find elements whose sibling index is less than the supplied index.
     - parameter index: 0-based index
     - returns: elements less than index
     */
    public func getElementsByIndexLessThan(_ index: Int)throws->Elements {
        return try Collector.collect(Evaluator.IndexLessThan(index), self)
    }
    
    /**
     Find elements whose sibling index is greater than the supplied index.
     - parameter index: 0-based index
     - returns: elements greater than index
     */
    public func getElementsByIndexGreaterThan(_ index: Int)throws->Elements {
        return try Collector.collect(Evaluator.IndexGreaterThan(index), self)
    }
    
    /**
     Find elements whose sibling index is equal to the supplied index.
     - parameter index: 0-based index
     - returns: elements equal to index
     */
    public func getElementsByIndexEquals(_ index: Int)throws->Elements {
        return try Collector.collect(Evaluator.IndexEquals(index), self)
    }
    
    /**
     Find elements that contain the specified string. The search is case insensitive. The text may appear directly
     in the element, or in any of its descendants. Whitespace in the string is normalized, like in ``text(trimAndNormaliseWhitespace:)``.
     - parameter searchText: to look for in the element's text
     - returns: elements that contain the string, case insensitive.
     - seealso: ``text(_:)``
     */
    public func getElementsContainingText(_ searchText: String)throws->Elements {
        return try Collector.collect(Evaluator.ContainsText(searchText), self)
    }
    
    /**
     Find elements that directly contain the specified string. The search is case insensitive. The text must appear directly
     in the element, not in any of its descendants. Whitespace in the string is normalized, like in ``ownText()``.
     - parameter searchText: to look for in the element's own text
     - returns: elements that contain the string, case insensitive.
     - seealso: ``ownText()``
     */
    public func getElementsContainingOwnText(_ searchText: String)throws->Elements {
        return try Collector.collect(Evaluator.ContainsOwnText(searchText), self)
    }
    
    /**
     Find elements whose text matches the supplied regular expression.
     - parameter pattern: regular expression to match text against
     - returns: elements matching the supplied regular expression.
     - seealso: ``text(_:)``
     */
    public func getElementsMatchingText(_ pattern: Pattern)throws->Elements {
        return try Collector.collect(Evaluator.Matches(pattern), self)
    }
    
    /**
     Find elements whose text matches the supplied regular expression.
     - parameter regex: regular expression to match text against. You can use [embedded flags](https://developer.apple.com/documentation/foundation/nsregularexpression#Flag-Options) (such as `(?i)` and `(?m)`) to control regex options.
     - returns: elements matching the supplied regular expression.
     - seealso: ``text(_:)``
     */
    public func getElementsMatchingText(_ regex: String)throws->Elements {
        let pattern: Pattern
        do {
            pattern = Pattern.compile(regex)
            try pattern.validate()
        } catch {
            throw Exception.Error(type: ExceptionType.IllegalArgumentException, Message: "Pattern syntax error: \(regex)")
        }
        return try getElementsMatchingText(pattern)
    }
    
    /**
     Find elements whose own text matches the supplied regular expression.
     - parameter pattern: regular expression to match text against
     - returns: elements matching the supplied regular expression.
     - seealso: ``ownText()``
     */
    public func getElementsMatchingOwnText(_ pattern: Pattern)throws->Elements {
        return try Collector.collect(Evaluator.MatchesOwn(pattern), self)
    }
    
    /**
     Find elements whose text matches the supplied regular expression.
     - parameter regex: regular expression to match text against. You can use [embedded flags](https://developer.apple.com/documentation/foundation/nsregularexpression#Flag-Options) (such as `(?i)` and `(?m)`) to control regex options.
     - returns: elements matching the supplied regular expression.
     - seealso: ``ownText()``
     */
    public func getElementsMatchingOwnText(_ regex: String)throws->Elements {
        let pattern: Pattern
        do {
            pattern = Pattern.compile(regex)
            try pattern.validate()
        } catch {
            throw Exception.Error(type: ExceptionType.IllegalArgumentException, Message: "Pattern syntax error: \(regex)")
        }
        return try getElementsMatchingOwnText(pattern)
    }
    
    /**
     Find all elements under this element (including self, and children of children).
     
     - returns: all elements
     */
    public func getAllElements()throws->Elements {
        return try Collector.collect(Evaluator.AllElements(), self)
    }
    
    /**
     Gets the combined text of this element and all its children. Whitespace is normalized and trimmed.
     
     For example, given HTML `<p>Hello  <b>there</b> now! </p>`, `p.text()` returns `"Hello there now!"`
     
     - returns: unencoded text, or empty string if none.
     - seealso: ``ownText()``, ``textNodes()``
     */
    class TextNodeVisitor: NodeVisitor {
        let accum: StringBuilder
        let trimAndNormaliseWhitespace: Bool
        init(_ accum: StringBuilder, trimAndNormaliseWhitespace: Bool) {
            self.accum = accum
            self.trimAndNormaliseWhitespace = trimAndNormaliseWhitespace
        }
        public func head(_ node: Node, _ depth: Int) {
            if let textNode = (node as? TextNode) {
                if trimAndNormaliseWhitespace {
                    Element.appendNormalisedText(accum, textNode)
                } else {
                    accum.append(textNode.getWholeTextUTF8())
                }
            } else if let element = (node as? Element) {
                if !accum.isEmpty &&
                    (element.isBlock() || element._tag.getNameUTF8() == UTF8Arrays.br) &&
                    !TextNode.lastCharIsWhitespace(accum) {
                    accum.append(UTF8Arrays.whitespace)
                }
            }
        }
        
        public func tail(_ node: Node, _ depth: Int) {
        }
    }

    @inline(__always)
    private func collectTextFast(_ accum: StringBuilder, trimAndNormaliseWhitespace: Bool) {
        var stack: ContiguousArray<Node> = []
        stack.reserveCapacity(childNodes.count + 1)
        stack.append(self)
        var lastWasWhite = false
        while let node = stack.popLast() {
            if let textNode = node as? TextNode {
                if trimAndNormaliseWhitespace {
                    Element.appendNormalisedTextTracking(accum, textNode, lastWasWhite: &lastWasWhite)
                } else {
                    let slice = textNode.wholeTextSlice()
                    accum.append(slice)
                    if let last = slice.last {
                        lastWasWhite = (last == TokeniserStateVars.spaceByte)
                    }
                }
                continue
            }
            if let element = node as? Element {
                if !accum.isEmpty &&
                    (element.isBlock() || Tag.isBr(element._tag)) &&
                    !lastWasWhite {
                    accum.append(UTF8Arrays.whitespace)
                    lastWasWhite = true
                }
            }
            let children = node.childNodes
            if !children.isEmpty {
                var i = children.count - 1
                while i >= 0 {
                    stack.append(children[i])
                    i -= 1
                }
            }
        }
    }

    @inline(__always)
    private func collectTextFastTrimmed(_ accum: StringBuilder) {
        var stack: ContiguousArray<(Node, Bool)> = []
        stack.reserveCapacity(childNodes.count + 1)
        stack.append((self, Element.preserveWhitespace(parent())))
        var lastWasWhite = false
        var blockExitDepth = -1
        var blockExitDepths: ContiguousArray<Int> = []
        var needsBlockSpace = false
        while !stack.isEmpty {
            if stack.count == blockExitDepth {
                blockExitDepth = blockExitDepths.popLast() ?? -1
                if !accum.isEmpty && !lastWasWhite {
                    needsBlockSpace = true
                }
            }
            let (node, inheritedWhitespace) = stack.removeLast()
            var preservesWhitespace = inheritedWhitespace
            if let textNode = node as? TextNode {
                if needsBlockSpace {
                    let slice = textNode.wholeTextSlice()
                    if !slice.isEmpty {
                        if !accum.isEmpty && !lastWasWhite {
                            if !preservesWhitespace || !slice[slice.startIndex].isWhitespace {
                                accum.append(UTF8Arrays.whitespace)
                                lastWasWhite = true
                            }
                        }
                        needsBlockSpace = false
                    }
                }
                Element.appendNormalisedTextTracking(
                    accum,
                    textNode,
                    preserveWhitespace: preservesWhitespace,
                    lastWasWhite: &lastWasWhite
                )
                continue
            }
            var separatesAfter = false
            if let element = node as? Element {
                let elementType = type(of: element)
                let isBuiltIn = (elementType == Element.self || elementType == Document.self || elementType == FormElement.self)
                if isBuiltIn {
                    preservesWhitespace = preservesWhitespace || element._tag.preserveWhitespace()
                } else {
                    // Custom parent views may differ from the traversal's structural parent.
                    preservesWhitespace = Element.preserveWhitespace(element)
                }
                let isBlock: Bool
                if isBuiltIn && type(of: element._tag) == Tag.self {
                    isBlock = element._tag.isBlock()
                    separatesAfter = element._tag.separatesTextAfter()
                } else {
                    isBlock = element.isBlock()
                    separatesAfter = isBlock && !element._tag.isDelInsOrS()
                }
                if !accum.isEmpty && (isBlock || Tag.isBr(element._tag)) && !lastWasWhite {
                    accum.append(UTF8Arrays.whitespace)
                    lastWasWhite = true
                    needsBlockSpace = false
                }
            }
            let children = node.childNodes
            if !children.isEmpty {
                if separatesAfter {
                    let exitDepth = stack.count
                    if exitDepth > 0 && exitDepth != blockExitDepth {
                        if blockExitDepth >= 0 {
                            blockExitDepths.append(blockExitDepth)
                        }
                        blockExitDepth = exitDepth
                    }
                }
                var i = children.count - 1
                while i >= 0 {
                    stack.append((children[i], preservesWhitespace))
                    i -= 1
                }
            }
        }
    }

    @inline(__always)
    private func collectTextFastRaw(_ accum: StringBuilder) {
        var stack: ContiguousArray<Node> = []
        stack.reserveCapacity(childNodes.count + 1)
        stack.append(self)
        var lastWasWhite = false
        while let node = stack.popLast() {
            if let textNode = node as? TextNode {
                let slice = textNode.wholeTextSlice()
                accum.append(slice)
                if let last = slice.last {
                    lastWasWhite = (last == TokeniserStateVars.spaceByte)
                }
                continue
            }
            if let element = node as? Element {
                if !accum.isEmpty &&
                    (element.isBlock() || Tag.isBr(element._tag)) &&
                    !lastWasWhite {
                    accum.append(UTF8Arrays.whitespace)
                    lastWasWhite = true
                }
            }
            let children = node.childNodes
            if !children.isEmpty {
                var i = children.count - 1
                while i >= 0 {
                    stack.append(children[i])
                    i -= 1
                }
            }
        }
    }
    
    public func text(trimAndNormaliseWhitespace: Bool = true) throws -> String {
        if trimAndNormaliseWhitespace {
            if let slice = singleTextNoWhitespaceSlice() {
                return String(decoding: slice, as: UTF8.self)
            }
            if childNodes.count == 1, let textNode = childNodes.first as? TextNode {
                let accum = StringBuilder()
                Element.appendNormalisedText(accum, textNode)
                if let first = accum.buffer.first, first.isWhitespace {
                    let trimmed = accum.buffer.trim()
                    return String(decoding: trimmed, as: UTF8.self)
                }
                accum.trimTrailingWhitespace()
                let text = String(decoding: accum.buffer, as: UTF8.self)
                return text
            }
            let accum: StringBuilder = StringBuilder(max(64, childNodes.count * 8))
            collectTextFastTrimmed(accum)
            if let first = accum.buffer.first, first.isWhitespace {
                let trimmed = accum.buffer.trim()
                return String(decoding: trimmed, as: UTF8.self)
            }
            accum.trimTrailingWhitespace()
            return String(decoding: accum.buffer, as: UTF8.self)
        }
        if childNodes.count == 1, let textNode = childNodes.first as? TextNode {
            return String(decoding: textNode.wholeTextSlice(), as: UTF8.self)
        }
        let accum: StringBuilder = StringBuilder(max(64, childNodes.count * 8))
        collectTextFastRaw(accum)
        return accum.toString()
    }
    
    public func textUTF8(trimAndNormaliseWhitespace: Bool = true) throws -> [UInt8] {
        if trimAndNormaliseWhitespace, let slice = singleTextNoWhitespaceSlice() {
            return Array(slice)
        }
        let accum: StringBuilder = StringBuilder(max(64, childNodes.count * 8))
        if trimAndNormaliseWhitespace {
            collectTextFastTrimmed(accum)
            if let first = accum.buffer.first, first.isWhitespace {
                return Array(accum.buffer.trim())
            }
            accum.trimTrailingWhitespace()
            return Array(accum.buffer)
        }
        collectTextFastRaw(accum)
        return Array(accum.buffer)
    }
    
    public func textUTF8Slice(trimAndNormaliseWhitespace: Bool = true) throws -> ArraySlice<UInt8> {
        if trimAndNormaliseWhitespace, let slice = singleTextNoWhitespaceSlice() {
            return slice.toArraySlice()
        }
        let accum: StringBuilder = StringBuilder(max(64, childNodes.count * 8))
        if trimAndNormaliseWhitespace {
            collectTextFastTrimmed(accum)
            if let first = accum.buffer.first, first.isWhitespace {
                return accum.buffer.trim()
            }
            accum.trimTrailingWhitespace()
            return accum.buffer
        }
        collectTextFastRaw(accum)
        return accum.buffer
    }

    @inline(__always)
    internal func textUTF8ByteSlice(trimAndNormaliseWhitespace: Bool = true) -> ByteSlice? {
        if trimAndNormaliseWhitespace, let slice = singleTextNoWhitespaceSlice() {
            return slice
        }
        return nil
    }

    @inline(__always)
    private func singleTextNoWhitespaceSlice() -> ByteSlice? {
        guard childNodes.count == 1, let textNode = childNodes.first as? TextNode else {
            return nil
        }
        let slice = textNode.wholeTextSlice()
        if slice.isEmpty {
            return slice
        }
        for b in slice {
            if b.isWhitespace ||
                b == StringUtil.utf8NBSPLead ||
                b == StringUtil.utf8NBSPTrail {
                return nil
            }
        }
        return slice
    }

    /**
     Gets the text owned by this element only; does not get the combined text of all children.
     
     For example, given HTML `<p>Hello <b>there</b> now!</p>`, `p.ownText()` returns `"Hello now!"`,
     whereas `p.text()` returns `"Hello there now!"`.
     Note that the text within the `b` element is not returned, as it is not a direct child of the `p` element.
     
     - returns: unencoded text, or empty string if none.
     - seealso: ``text(_:)``, ``textNodes()``
     */
    public func ownText() -> String {
        let sb: StringBuilder = StringBuilder()
        ownText(sb)
        return sb.toString().trim()
    }
    
    /**
     Gets the text owned by this element only; does not get the combined text of all children.
     
     For example, given HTML `<p>Hello <b>there</b> now!</p>`, `p.ownText()` returns `"Hello now!"`,
     whereas `p.text()` returns `"Hello there now!"`.
     Note that the text within the `b` element is not returned, as it is not a direct child of the `p` element.
     
     - returns: unencoded text, or empty string if none.
     - seealso: ``text(_:)``, ``textNodes()``
     */
    public func ownTextUTF8() -> [UInt8] {
        let sb: StringBuilder = StringBuilder()
        ownText(sb)
        if let first = sb.buffer.first, first.isWhitespace {
            return Array(sb.buffer.trim())
        }
        sb.trimTrailingWhitespace()
        return Array(sb.buffer)
    }
    
    private func ownText(_ accum: StringBuilder) {
        let preserve = Element.preserveWhitespace(self)
        for child: Node in childNodes {
            if let textNode = (child as? TextNode) {
                let text = textNode.wholeTextSlice()
                let shouldPreserve = textNode.parentNode === self ? preserve : Element.preserveWhitespace(textNode.parentNode)
                if shouldPreserve {
                    accum.append(text)
                } else {
                    StringUtil.appendNormalisedWhitespace(
                        accum,
                        string: text,
                        stripLeading: accum.isEmpty || TextNode.lastCharIsWhitespace(accum)
                    )
                }
            } else if let child =  (child as? Element) {
                Element.appendWhitespaceIfBr(child, accum)
            }
        }
    }
    
    private static func appendNormalisedText(_ accum: StringBuilder, _ textNode: TextNode) {
        let text = textNode.wholeTextSlice()
        if Element.preserveWhitespace(textNode.parentNode) {
            accum.append(text)
            return
        }
        StringUtil.appendNormalisedWhitespace(
            accum,
            string: text,
            stripLeading: accum.isEmpty || TextNode.lastCharIsWhitespace(accum)
        )
    }

    @inline(__always)
    private static func appendNormalisedTextTracking(_ accum: StringBuilder,
                                                     _ textNode: TextNode,
                                                     lastWasWhite: inout Bool) {
        let text = textNode.wholeTextSlice()
        if Element.preserveWhitespace(textNode.parentNode) {
            accum.append(text)
            if let last = text.last {
                lastWasWhite = (last == TokeniserStateVars.spaceByte)
            }
            return
        }
        StringUtil.appendNormalisedWhitespace(
            accum,
            string: text,
            stripLeading: accum.isEmpty || lastWasWhite,
            lastWasWhite: &lastWasWhite
        )
    }

    @inline(__always)
    private static func appendNormalisedTextTracking(_ accum: StringBuilder,
                                                     _ textNode: TextNode,
                                                     preserveWhitespace: Bool,
                                                     lastWasWhite: inout Bool) {
        let text = textNode.wholeTextSlice()
        if preserveWhitespace {
            accum.append(text)
            if let last = text.last {
                lastWasWhite = (last == TokeniserStateVars.spaceByte)
            }
            return
        }
        StringUtil.appendNormalisedWhitespace(
            accum,
            string: text,
            stripLeading: accum.isEmpty || lastWasWhite,
            lastWasWhite: &lastWasWhite
        )
    }

    @inline(__always)
    internal func containsNormalizedTextASCII(_ needleLower: [UInt8]) throws -> Bool {
        return Element.containsTextASCII(needleLower, in: try textUTF8())
    }

    @inline(__always)
    internal func containsOwnTextASCII(_ needleLower: [UInt8]) -> Bool {
        return Element.containsTextASCII(needleLower, in: ownTextUTF8())
    }

    private static func containsTextASCII(_ needleLower: [UInt8], in text: [UInt8]) -> Bool {
        guard !needleLower.isEmpty else { return false }
        // Reuse the public getters' normalization instead of maintaining a
        // second streaming normalizer (preserveWhitespace and final trim matter).
        // Byte matching is equivalent to String.contains only for ASCII text:
        // Unicode lowercasing and grapheme boundaries can change the answer.
        if StringUtil.isAscii(text) {
            return StringUtil.containsLowercaseAscii(text, needleLower)
        }
        return String(decoding: text, as: UTF8.self).lowercased()
            .contains(String(decoding: needleLower, as: UTF8.self))
    }

    private static func appendWhitespaceIfBr(_ element: Element, _ accum: StringBuilder) {
        if (Tag.isBr(element._tag) && !TextNode.lastCharIsWhitespace(accum)) {
            accum.append(UTF8Arrays.whitespace)
        }
    }
    
    static func preserveWhitespace(_ node: Node?) -> Bool {
        // Whitespace preservation is inherited through all intervening markup.
        // Walk iteratively so deeply nested inline elements remain stack safe.
        var current = node as? Element
        while let element = current {
            if element._tag.preserveWhitespace() { return true }
            current = element.parent()
        }
        return false
    }
    
    /**
     Set the text of this element. Any existing contents (text or elements) will be cleared
     - parameter text: unencoded text
     - returns: this element
     */
    @discardableResult
    @inline(__always)
    public func text(_ text: String) throws -> Element {
        empty()
        let textNode: TextNode = TextNode(text.utf8Array, baseUri)
        try appendChild(textNode)
        return self
    }
    
    /**
     Test if this element has any text content (that is not just whitespace).
     - returns: true if element has non-blank text content.
     */
    public func hasText() -> Bool {
        var pending: [ArraySlice<Node>]? = nil
        var slice = childNodes[...]
        while true {
            while let current = slice.first {
                slice.removeFirst()
                if let textNode = current as? TextNode {
                    if !textNode.isBlank() {
                        return true
                    }
                } else if let el = current as? Element, !el.childNodes.isEmpty {
                    if !slice.isEmpty {
                        if pending == nil { pending = [slice] } else { pending!.append(slice) }
                    }
                    slice = el.childNodes[...]
                }
            }
            guard let next = pending?.popLast() else {
                return false
            }
            slice = next
        }
    }
    
    /**
     Get the combined script/style data and comment contents in descendant document order.
     Ordinary text and declaration nodes are excluded; whitespace is preserved.
     - returns: the data, or empty string if none
     - seealso: ``dataNodes()``
     */
    public func data() -> String {
        let accum = StringBuilder()
        var pending = Array(childNodes.reversed())
        while let node = pending.popLast() {
            if let data = node as? DataNode {
                if type(of: data) == DataNode.self {
                    accum.append(data.wholeDataSlice())
                } else {
                    // Preserve public getter overrides on custom DataNode subclasses.
                    accum.append(data.getWholeDataUTF8())
                }
            } else if let comment = node as? Comment {
                accum.append(comment.getDataUTF8())
            } else if let element = node as? Element {
                pending.append(contentsOf: element.childNodes.reversed())
            }
        }
        return accum.toString()
    }

    /// Case-insensitive ASCII search across `data()` contents without allocating
    /// a concatenated `String`. Returns `nil` if any data/comment node contains
    /// non-ASCII bytes so callers fall back to Unicode-aware `String` matching.
    internal func containsDataASCII(_ needleLower: [UInt8]) -> Bool? {
        guard !needleLower.isEmpty else { return false }
        var pieces: [ByteSlice] = []
        var pending = Array(childNodes.reversed())
        while let node = pending.popLast() {
            if let data = node as? DataNode {
                let slice: ByteSlice = type(of: data) == DataNode.self
                    ? data.wholeDataSlice()
                    : ByteSlice.fromArray(data.getWholeDataUTF8())
                if !slice.isEmpty {
                    guard StringUtil.isAscii(slice) else { return nil }
                    pieces.append(slice)
                }
            } else if let comment = node as? Comment {
                let slice = ByteSlice.fromArray(comment.getDataUTF8())
                if !slice.isEmpty {
                    guard StringUtil.isAscii(slice) else { return nil }
                    pieces.append(slice)
                }
            } else if let element = node as? Element {
                pending.append(contentsOf: element.childNodes.reversed())
            }
        }
        guard !pieces.isEmpty else { return false }
        for piece in pieces {
            if StringUtil.containsLowercaseAscii(piece, needleLower) {
                return true
            }
        }
        guard pieces.count > 1 else { return false }
        let accum = StringBuilder()
        for piece in pieces {
            accum.append(piece)
        }
        return StringUtil.containsLowercaseAscii(ByteSlice.fromArray(Array(accum.buffer)), needleLower)
    }
    
    /**
     Gets the literal value of this element's "class" attribute, which may include multiple class names, space
     separated. (E.g. on `;` returns, "`y`")
     - returns: The literal class attribute, or an empty string if no class attribute set.
     */
    public func className() throws -> String {
        guard let attributes else { return "" }
        let slice = Element.trimClassWhitespace(try attributes.getIgnoreCaseSlice(key: Element.classString))
        return String(decoding: slice, as: UTF8.self)
    }
    
    /**
     Gets the literal value of this element's "class" attribute, which may include multiple class names, space
     separated. (E.g. on `;` returns, "`y`")
     - returns: The literal class attribute, or an empty array if no class attribute set.
     */
    public func classNameUTF8() throws -> [UInt8] {
        guard let attributes else { return [] }
        return Element.trimClassWhitespace(try attributes.getIgnoreCaseSlice(key: Element.classString)).toArray()
    }
    
    /**
     Get all of the element's class names. E.g. on element `<div class="header gray">`,
     returns a set of two elements `"header", "gray"`. Note that modifications to this set are not pushed to
     the backing `class` attribute; use the ``classNames(_:)`` method to persist them.
     - returns: set of classnames, empty if no class attribute
     */
    @inlinable
    public func unorderedClassNamesUTF8() throws -> [ArraySlice<UInt8>] {
        guard let attributes else { return [] }
        let input = try attributes.getIgnoreCaseSlice(key: Element.classString)
        var result: [ArraySlice<UInt8>] = []
        result.reserveCapacity(Int(ceil(CGFloat(input.underestimatedCount) / 10)))
        var i = 0
        let len = input.count
        
        while i < len {
            // Skip any leading whitespace
            while i < len && StringUtil.isAsciiWhitespaceByte(input[i]) {
                i += 1
            }
            let start = i
            
            // Find the end of the class name
            while i < len && !StringUtil.isAsciiWhitespaceByte(input[i]) {
                i += 1
            }
            
            if start < i {
                let token = input[start..<i].toArray()
                result.append(ArraySlice(token))
            }
        }
        
        return result
    }
    
    /**
     Get all of the element's class names. E.g. on element `<div class="header gray">`,
     returns a set of two elements `"header", "gray"`. Note that modifications to this set are not pushed to
     the backing `class` attribute; use the ``classNames(_:)`` method to persist them.
     - returns: set of classnames, empty if no class attribute
     */
    @inlinable
    public func classNamesUTF8() throws -> OrderedSet<[UInt8]> {
        guard let attributes else { return OrderedSet<[UInt8]>() }
        let input = try attributes.getIgnoreCaseSlice(key: Element.classString)
        let set = OrderedSet<[UInt8]>()
        var i = 0
        let len = input.count
        
        while i < len {
            // Skip any leading whitespace
            while i < len && StringUtil.isAsciiWhitespaceByte(input[i]) {
                i += 1
            }
            let start = i
            
            // Find the end of the class name
            while i < len && !StringUtil.isAsciiWhitespaceByte(input[i]) {
                i += 1
            }
            
            if start < i {
                set.append(input[start..<i].toArray())
            }
        }
        
        return set
    }
    
    /**
     Get all of the element's class names. E.g. on element `<div class="header gray">`,
     returns a set of two elements `"header", "gray"`. Note that modifications to this set are not pushed to
     the backing `class` attribute; use the ``classNames(_:)`` method to persist them.
     - returns: set of classnames, empty if no class attribute
     */
    public func classNames() throws -> OrderedSet<String> {
        guard let attributes else { return OrderedSet<String>() }
        let utf8ClassName = try attributes.getIgnoreCaseSlice(key: Element.classString)
        let classNames = OrderedSet<String>()
        let len = utf8ClassName.count
        var i = 0
        while i < len {
            while i < len && StringUtil.isAsciiWhitespaceByte(utf8ClassName[i]) {
                i += 1
            }
            let start = i
            while i < len && !StringUtil.isAsciiWhitespaceByte(utf8ClassName[i]) {
                i += 1
            }
            if start < i {
                classNames.append(String(decoding: utf8ClassName[start..<i], as: UTF8.self))
            }
        }
        
        return classNames
    }
    
    /**
     Set the element's `class` attribute to the supplied class names.
     - parameter classNames: set of classes
     - returns: this element, for chaining
     */
    @discardableResult
    public func classNames(_ classNames: OrderedSet<String>) throws -> Element {
        _ = ensureAttributes()
        try attributes?.put(attributeKeyForWrite(Element.classString), StringUtil.join(classNames, sep: " ").utf8Array)
        return self
    }

    private func setClassNamesUTF8(_ classNames: OrderedSet<[UInt8]>) throws {
        _ = ensureAttributes()
        var joined = [UInt8]()
        if !classNames.isEmpty {
            var byteCount = classNames.count - 1
            for className in classNames {
                byteCount += className.count
            }
            joined.reserveCapacity(byteCount)
        }
        for (index, className) in classNames.enumerated() {
            if index > 0 {
                joined.append(UInt8(ascii: " "))
            }
            joined.append(contentsOf: className)
        }
        try attributes?.put(attributeKeyForWrite(Element.classString), joined)
    }
    
    /**
     Tests if this element has a class. Case insensitive.
     - parameter className: name of class to check for
     - returns: true if it does, false if not
     */
    // performance sensitive
    @inline(__always)
    public func hasClass(_ className: String) -> Bool {
        hasClass(className.utf8Array)
    }
    
    /**
     Tests if this element has a class. Case insensitive.
     - parameter className: name of class to check for
     - returns: true if it does, false if not
     */
    // performance sensitive
    public func hasClass(_ className: [UInt8]) -> Bool {
        DebugTrace.log("Element.hasClass(bytes): \(String(decoding: className, as: UTF8.self))")
        guard let attributes,
              let classAttr = try? attributes.getIgnoreCaseSlice(key: Element.classString),
              !classAttr.isEmpty else {
            DebugTrace.log("Element.hasClass: no class attr")
            return false
        }
        let len = classAttr.count
        let wantLen = className.count
        if len == 0 || len < wantLen || wantLen == 0 {
            DebugTrace.log("Element.hasClass: len mismatch")
            return false
        }
        if len == wantLen {
            // Equal-length attributes can still contain multiple classes or
            // surrounding whitespace. An escaped class identifier must never
            // match that entire class list as though it were one token.
            return classAttr.withUnsafeBytes { bytes in
                for i in bytes.indices {
                    let byte = bytes[i]
                    if StringUtil.isAsciiWhitespaceByte(byte) ||
                        Attributes.asciiLowercase(byte) != Attributes.asciiLowercase(className[i]) {
                        return false
                    }
                }
                return true
            }
        }

        @inline(__always)
        func equalsIgnoreCaseSlice(_ bytes: ByteSlice, _ start: Int, _ length: Int, _ other: [UInt8]) -> Bool {
            if length != other.count { return false }
            var i = 0
            while i < length {
                let b = bytes[start + i]
                let o = other[i]
                let lowerB = (b >= 65 && b <= 90) ? (b &+ 32) : b
                let lowerO = (o >= 65 && o <= 90) ? (o &+ 32) : o
                if lowerB != lowerO {
                    return false
                }
                i &+= 1
            }
            return true
        }

        var i = 0
        var tokenStart = 0
        var inToken = false
        while i < len {
            let b = classAttr[i]
            if StringUtil.isAsciiWhitespaceByte(b) {
                if inToken {
                    let tokenLen = i - tokenStart
                    if tokenLen == wantLen && equalsIgnoreCaseSlice(classAttr, tokenStart, tokenLen, className) {
                        return true
                    }
                    inToken = false
                }
            } else if !inToken {
                inToken = true
                tokenStart = i
            }
            i &+= 1
        }
        if inToken {
            let tokenLen = len - tokenStart
            if tokenLen == wantLen && equalsIgnoreCaseSlice(classAttr, tokenStart, tokenLen, className) {
                return true
            }
        }
        return false
    }
    
    /**
     Add a class name to this element's `class` attribute.
     - parameter className: class name to add
     - returns: this element
     */
    @discardableResult
    @inline(__always)
    public func addClass(_ className: String) throws -> Element {
        let classes = try classNamesUTF8()
        classes.append(className.utf8Array)
        try setClassNamesUTF8(classes)
        return self
    }
    
    /**
     Remove a class name from this element's `class` attribute.
     - parameter className: class name to remove
     - returns: this element
     */
    @discardableResult
    @inline(__always)
    public func removeClass(_ className: String) throws -> Element {
        let classes = try classNamesUTF8()
        classes.remove(className.utf8Array)
        try setClassNamesUTF8(classes)
        return self
    }
    
    /**
     Toggle a class name on this element's `class` attribute: if present, remove it; otherwise add it.
     - parameter className: class name to toggle
     - returns: this element
     */
    @discardableResult
    @inline(__always)
    public func toggleClass(_ className: String) throws -> Element {
        let classNameBytes = className.utf8Array
        let classes = try classNamesUTF8()
        if classes.contains(classNameBytes) {
            classes.remove(classNameBytes)
        } else {
            classes.append(classNameBytes)
        }
        try setClassNamesUTF8(classes)
        
        return self
    }
    
    /**
     Get the value of a form element (input, textarea, option, etc).
     An option without a `value` attribute uses its text as the value.
     - returns: the value of the form element, or empty string if not set.
     */
    @inline(__always)
    public func val() throws -> String {
        if _tag.tagId == .textarea {
            return try text()
        } else if _tag.tagId == .option && !hasAttr(UTF8Arrays.value) {
            // HTML uses the option's text as its submitted value when the
            // value attribute is absent. An explicitly empty value remains empty.
            return try text()
        } else {
            return try attr("value")
        }
    }
    
    /**
     Set the value of a form element (input, textarea, etc).
     - parameter value: value to set
     - returns: this element (for chaining)
     */
    @discardableResult
    @inline(__always)
    public func val(_ value: String) throws -> Element {
        if _tag.tagId == .textarea {
            try text(value)
        } else {
            try attr("value", value)
        }
        return self
    }
    
    /// HTML raw-text parents cannot escape or pretty-print their child text:
    /// character references and added whitespace would become literal content.
    @inline(__always)
    internal func serializesAsRawText() -> Bool {
        // Unknown XML vocabularies emitted as HTML acquire HTML lexical
        // semantics on reparse. Known SVG/MathML nodes retain foreign escaping.
        guard elementNamespace != .svg && elementNamespace != .mathml else { return false }
        switch _tag.tagId {
        case .script, .style, .iframe, .noembed, .noframes, .plaintext:
            return true
        case .none:
            return _tag.getNameNormalUTF8() == UTF8Arrays.xmp
        default:
            return false
        }
    }

    @inline(__always)
    override func outerHtmlHead(_ accum: StringBuilder, _ depth: Int, _ out: OutputSettings) throws {
        if (out.prettyPrint() && (_tag.formatAsBlock() || (parent() != nil && parent()!.tag().formatAsBlock()) || out.outline())) {
            if !accum.isEmpty {
                indent(accum, depth, out)
            }
        }
        accum
            .append(UTF8Arrays.tagStart)
            .append(tagNameUTF8())
        try attributes?.html(accum: accum, out: out)
        
        // selfclosing includes unknown tags, isEmpty defines tags that are always empty
        if ((elementNamespace == .html || out.syntax() == .xml) && childNodes.isEmpty && _tag.isSelfClosing()) {
            if (out.syntax() == OutputSettings.Syntax.html && _tag.isEmpty()) {
                accum.append(UTF8Arrays.selfClosingTagEnd) // <img /> for "always empty" tags. selfclosing is ignored but retained for xml/xhtml compatibility
            } else {
                accum.append(UTF8Arrays.selfClosingTagEnd) // <img /> in xml
            }
        } else {
            accum.append(UTF8Arrays.tagEnd)
            // HTML parsing consumes one initial line feed after these start tags.
            // Empty text nodes emit nothing, but a comment or element ends that rule.
            if consumesInitialLineFeed, out.syntax() == .html {
                for child in childNodes {
                    guard let text = child as? TextNode else { break }
                    guard let first = text.wholeTextSlice().first else { continue }
                    if first == TokeniserStateVars.newLineByte || first == TokeniserStateVars.carriageReturnByte {
                        accum.append(UTF8Arrays.newline)
                    }
                    break
                }
            }
        }
    }
    
    @inline(__always)
    override func outerHtmlTail(_ accum: StringBuilder, _ depth: Int, _ out: OutputSettings) {
        if (!((elementNamespace == .html || out.syntax() == .xml) && childNodes.isEmpty && _tag.isSelfClosing())) {
            if (out.prettyPrint() && !(out.syntax() == .html && serializesAsRawText()) && (!childNodes.isEmpty && (
                _tag.formatAsBlock() || (out.outline() && (childNodes.count > 1 || (childNodes.count == 1 && !(((childNodes[0] as? TextNode) != nil)))))
            ))) {
                indent(accum, depth, out)
            }
            accum.append(UTF8Arrays.endTagStart).append(tagNameUTF8()).append(UTF8Arrays.tagEnd)
        }
    }
    
    /**
     Retrieves the element's inner HTML. E.g. on a `<div>` with one empty `<p>`, would return
     `<p></p>`. (Whereas ``Node/outerHtml()`` would return `<div><p></p></div>`.)
     
     - returns: String of HTML.
     - seealso: ``Node/outerHtml()``
     */
    @inline(__always)
    public func html() throws -> String {
        let accum = StringBuilder.acquire(estimatedOuterHtmlCapacity())
        defer { StringBuilder.release(accum) }
        let out = getOutputSettings()
        try html2(accum, out)
        if out.prettyPrint() {
            return String(decoding: accum.buffer.trim(), as: UTF8.self)
        }
        return String(decoding: accum.buffer, as: UTF8.self)
    }
    
    /// Retrieves this element's inner HTML as UTF-8 bytes.
    ///
    /// This is the recommended UTF-8 serializer for almost all callers. It uses
    /// SwiftSoup's normal source-reuse behavior and rebuilds modified nodes as needed.
    /// For a `<div>` containing one empty `<p>`, this returns `<p></p>`.
    @inline(__always)
    public func htmlUTF8() throws -> [UInt8] {
        let accum = StringBuilder.acquire(estimatedOuterHtmlCapacity())
        defer { StringBuilder.release(accum) }
        let out = getOutputSettings()
        try html2(accum, out)
        return Array(out.prettyPrint() ? accum.buffer.trim() : accum.buffer)
    }

    // MARK: - Advanced serialization performance tuning

    /// Serializes this element's children without reusing parsed source text.
    ///
    /// This is an advanced performance-tuning API. Most callers should use
    /// ``htmlUTF8()``; disable source reuse only after benchmarking a workload
    /// with dense mutations.
    @inline(__always)
    public func htmlUTF8WithoutSourceReuse() throws -> [UInt8] {
        let accum = StringBuilder.acquire(estimatedOuterHtmlCapacity())
        defer { StringBuilder.release(accum) }
        let outputSettings = getOutputSettings()
        for node in childNodes {
            try node.outerHtmlFastWithoutSourceReuse(accum, 0, outputSettings)
        }
        return Array(outputSettings.prettyPrint() ? accum.buffer.trim() : accum.buffer)
    }
    
    @inline(__always)
    private func html2(_ accum: StringBuilder, _ out: OutputSettings) throws {
        for node in childNodes {
            try node.outerHtmlFast(accum, 0, out, allowRawSource: true)
        }
    }
    
    @inline(__always)
    open override func html(_ appendable: StringBuilder) throws -> StringBuilder {
        let out = getOutputSettings()
        for node in childNodes {
            try node.outerHtmlFast(appendable, 0, out, allowRawSource: true)
        }
        return appendable
    }
    
    /**
     * Set this element's inner HTML. The fragment is parsed before existing children are replaced.
     * - parameter html: HTML to parse and set into this element
     * - returns: this element
     * - seealso: ``append(_:)``
     */
    @discardableResult
    @inline(__always)
    public func html(_ html: String) throws -> Element {
        let nodes = try Parser.parseMutationFragment(html.utf8Array, self, getBaseUriUTF8())
        empty()
        try addChildren(nodes)
        return self
    }
    
    @inline(__always)
    public override func copy(with zone: NSZone? = nil) -> Any {
        let clone = Element(_tag, baseUri!, skipChildReserve: true)
        clone.elementNamespace = elementNamespace
        clone.usesXMLAttributeNames = usesXMLAttributeNames
        return copy(clone: clone)
    }
    
    @inline(__always)
    public override func copy(parent: Node?) -> Node {
        let clone = Element(_tag, baseUri!, skipChildReserve: true)
        clone.elementNamespace = elementNamespace
        clone.usesXMLAttributeNames = usesXMLAttributeNames
        return copy(clone: clone, parent: parent)
    }

    @inline(__always)
    override func copyForDeepClone(parent: Node?) -> Node {
        let clone = Element(_tag, baseUri!, skipChildReserve: true)
        clone.elementNamespace = elementNamespace
        clone.usesXMLAttributeNames = usesXMLAttributeNames
        return copy(
            clone: clone,
            parent: parent,
            copyChildren: false,
            rebuildIndexes: false,
            suppressQueryIndexDirty: true,
            isOwnedByParent: true
        )
    }
    
    @inline(__always)
    public override func copy(clone: Node, parent: Node?) -> Node {
        (clone as? Element)?.elementNamespace = elementNamespace
        (clone as? Element)?.usesXMLAttributeNames = usesXMLAttributeNames
        return super.copy(clone: clone, parent: parent)
    }
    
    public static func ==(lhs: Element, rhs: Element) -> Bool {
        guard lhs as Node == rhs as Node else {
            return false
        }
        
        return lhs._tag == rhs._tag
    }
    
    override public func hash(into hasher: inout Hasher) {
        // Equality requires node identity; changing the tag must not change the hash.
        super.hash(into: &hasher)
    }
}

internal extension Element {
    final class IndexBuilderVisitor: NodeVisitor {
        private let handler: (Element) -> Void
        
        init(_ handler: @escaping (Element) -> Void) {
            self.handler = handler
        }
        
        func head(_ node: Node, _ depth: Int) {
            if let element = node as? Element {
                handler(element)
            }
        }
        
        func tail(_ node: Node, _ depth: Int) {
            // void
        }
    }
    
    @usableFromInline
    @inline(__always)
    func markQueryIndexesDirty(mayChangeBase: Bool = true) {
        guard !isInBulkBuild() else { return }
        var current: Node? = self
        while let node = current {
            if let el = node as? Element {
                el.isTagQueryIndexDirty = true
                el.tagQueryIndexIsComplete = false
                el.isClassQueryIndexDirty = true
                el.isIdQueryIndexDirty = true
                el.isAttributeQueryIndexDirty = true
                el.isAttributeValueQueryIndexDirty = true
                el.invalidateSelectorResultCache()
                if let document = el as? Document {
                    document.invalidateShellElementCache()
                    if mayChangeBase { document.needsHTMLBaseRefresh = true }
                }
            }
            current = node.parentNode
        }
    }
    
    @usableFromInline
    @inline(__always)
    func markTagQueryIndexDirty() {
        guard !isInBulkBuild() else { return }
        var current: Node? = self
        while let node = current {
            if let el = node as? Element {
                el.isTagQueryIndexDirty = true
                el.tagQueryIndexIsComplete = false
                el.invalidateSelectorResultCache()
                if let document = el as? Document {
                    document.invalidateShellElementCache()
                    document.needsHTMLBaseRefresh = true
                }
            }
            current = node.parentNode
        }
    }
    
    /// Invalidates all attribute-derived indexes in a single ancestor walk.
    @usableFromInline
    @inline(__always)
    func markAttributeQueryIndexesDirty() {
        guard !isInBulkBuild() else { return }
        var current: Node? = self
        while let node = current {
            if let element = node as? Element {
                element.isClassQueryIndexDirty = true
                element.isIdQueryIndexDirty = true
                element.isAttributeQueryIndexDirty = true
                element.isAttributeValueQueryIndexDirty = true
                element.invalidateSelectorResultCache()
                if let document = element as? Document, isHTMLBase {
                    document.needsHTMLBaseRefresh = true
                }
            }
            current = node.parentNode
        }
    }

    @usableFromInline
    @inline(__always)
    func markClassQueryIndexDirty() {
        guard !isInBulkBuild() else { return }
        var current: Node? = self
        while let node = current {
            if let el = node as? Element {
                el.isClassQueryIndexDirty = true
                el.invalidateSelectorResultCache()
            }
            current = node.parentNode
        }
    }
    
    @usableFromInline
    @inline(__always)
    func markIdQueryIndexDirty() {
        guard !isInBulkBuild() else { return }
        var current: Node? = self
        while let node = current {
            if let el = node as? Element {
                el.isIdQueryIndexDirty = true
                el.invalidateSelectorResultCache()
            }
            current = node.parentNode
        }
    }
    
    @usableFromInline
    @inline(__always)
    func markAttributeQueryIndexDirty() {
        guard !isInBulkBuild() else { return }
        var current: Node? = self
        while let node = current {
            if let el = node as? Element {
                el.isAttributeQueryIndexDirty = true
                el.invalidateSelectorResultCache()
            }
            current = node.parentNode
        }
    }
    
    @usableFromInline
    @inline(__always)
    func markAttributeValueQueryIndexDirty() {
        guard !isInBulkBuild() else { return }
        var current: Node? = self
        while let node = current {
            if let el = node as? Element {
                el.isAttributeValueQueryIndexDirty = true
                el.invalidateSelectorResultCache()
            }
            current = node.parentNode
        }
    }
    
    @usableFromInline
    @inline(__always)
    func markAttributeValueQueryIndexDirty(for key: [UInt8]) {
        let normalizedKey = key.lowercased()
        if Element.isHotAttributeKey(normalizedKey) {
            markAttributeValueQueryIndexDirty()
        }
    }

    @usableFromInline
    @inline(__always)
    func cachedSelectorResult(_ query: String) -> Elements? {
        guard selectorResultCache != nil else { return nil }
        // Versions belong to a particular tree. A released or reparented root
        // cannot validate this snapshot, even if the new tree has the same version.
        guard let root = selectorResultCacheRoot, root.parentNode == nil else {
            invalidateSelectorResultCache()
            return nil
        }
        let currentTextVersion = root.textMutationVersion
        if currentTextVersion != selectorResultTextVersion {
            invalidateSelectorResultCache()
            selectorResultTextVersion = currentTextVersion
            return nil
        }
        // A base edit in the head also affects absolute-URL queries on the body.
        (root as? Document)?.refreshHTMLBaseIfNeeded()
        guard let cache = selectorResultCache else { return nil }
        if let result = cache.get(query) {
            recordSelectorQuery(query, hit: true)
            // Results are mutable collections. Share their array storage, not the
            // collection object, so callers cannot modify the cached snapshot.
            return result.materialize(owner: self)
        }
        recordSelectorQuery(query, hit: false)
        return nil
    }

    @usableFromInline
    @inline(__always)
    func storeSelectorResult(_ query: String, _ result: Elements) {
        // A cached result must not retain its owner. Selectors visit the root
        // first, so represent that leading element with a marker instead.
        // Keep custom collections and nonstandard owner placement uncached.
        guard type(of: result) == Elements.self else { return }
        let elements = result.array()
        let includesOwner = elements.first === self
        guard !elements.dropFirst(includesOwner ? 1 : 0).contains(where: { $0 === self }) else { return }
        let hadCache = selectorResultCache != nil
        if selectorResultCache == nil {
            selectorResultCache = SelectorResultCache(capacity: Element.selectorResultCacheCapacity)
            selectorQueryStats = SelectorQueryStats(
                windowSize: Element.selectorResultCacheCapacity * Element.selectorResultCacheScanWindowMultiplier
            )
        }
        if !hadCache {
            recordSelectorQuery(query, hit: false)
        }
        if selectorResultCacheRoot == nil || selectorResultCacheRoot?.parentNode != nil {
            selectorResultCacheRoot = textMutationRoot()
        }
        if let root = selectorResultCacheRoot {
            selectorResultTextVersion = root.textMutationVersion
        } else {
            selectorResultTextVersion = textMutationVersionToken()
        }
        if selectorCacheBypassRemaining > 0 {
            selectorCacheBypassRemaining &-= 1
            return
        }
        selectorResultCache?.put(query, SelectorResultCache.Result(
            elements: includesOwner ? Array(elements.dropFirst()) : elements,
            includesOwner: includesOwner
        ))
    }

    @usableFromInline
    @inline(__always)
    func invalidateSelectorResultCache() {
        if let cache = selectorResultCache {
            // Releasing snapshots can run node deinitializers that mutate this
            // tree again. Publish invalidation before releasing those nodes so
            // a nested mutation cannot clear the same storage reentrantly.
            selectorResultCache = nil
            selectorResultCacheRoot = nil
            selectorCacheBypassRemaining = 0
            selectorQueryStats = nil
            cache.clear()
        }
    }

    @inline(__always)
    private func recordSelectorQuery(_ query: String, hit: Bool) {
        guard let stats = selectorQueryStats else { return }
        stats.record(query, hit: hit)
        guard selectorCacheBypassRemaining == 0 else { return }
        let total = stats.totalCount()
        if total < stats.windowSize { return }
        let uniqueCount = stats.uniqueCount()
        let uniqueThreshold = (Element.selectorResultCacheCapacity
                               * Element.selectorResultCacheScanUniqueThresholdNumerator)
                               / Element.selectorResultCacheScanUniqueThresholdDenominator
        if uniqueCount >= uniqueThreshold {
            let hits = stats.hitsInWindow()
            if hits * 1000 < total * Element.selectorResultCacheScanHitRatePermille {
                selectorCacheBypassRemaining = stats.windowSize
                stats.reset()
            }
        }
    }
    
    @usableFromInline
    @inline(__always)
    static func isHotAttributeKey(_ normalizedKey: ByteSlice) -> Bool {
        return hotAttributeIndexKeys.contains(normalizedKey)
    }

    @usableFromInline
    @inline(__always)
    static func isHotAttributeKey(_ normalizedKey: [UInt8]) -> Bool {
        return isHotAttributeKey(ByteSlice.fromArray(normalizedKey))
    }

    @inline(__always)
    private func traverseElementsDepthFirst(_ visitor: (Element) -> Void) {
        var stack: [Element] = []
        stack.reserveCapacity(childNodes.count + 1)
        stack.append(self)
        while let element = stack.popLast() {
            visitor(element)
            let children = element.childNodes
            if !children.isEmpty {
                for child in children.reversed() {
                    if let childElement = child as? Element {
                        stack.append(childElement)
                    }
                }
            }
        }
    }

    @usableFromInline
    @inline(__always)
    func materializeAttributesRecursively() {
        traverseElementsDepthFirst { element in
            element.attributes?.ensureMaterialized()
        }
    }

    // Class tokens use HTML ASCII whitespace; U+000B is part of a token.
    private static func trimClassWhitespace(_ bytes: ByteSlice) -> ByteSlice {
        return bytes.withUnsafeBytes { buffer in
            var start = 0
            var end = buffer.count
            while start < end, StringUtil.isAsciiWhitespaceByte(buffer[start]) { start += 1 }
            while start < end, StringUtil.isAsciiWhitespaceByte(buffer[end - 1]) { end -= 1 }
            return bytes[start..<end]
        }
    }

    @inline(__always)
    private static func forEachClassName(in bytes: [UInt8], _ visitor: (ArraySlice<UInt8>) -> Void) {
        var i = 0
        let len = bytes.count
        while i < len {
            while i < len && StringUtil.isAsciiWhitespaceByte(bytes[i]) {
                i &+= 1
            }
            let start = i
            while i < len && !StringUtil.isAsciiWhitespaceByte(bytes[i]) {
                i &+= 1
            }
            if start < i {
                visitor(bytes[start..<i])
            }
        }
    }

    @inline(__always)
    private static func forEachClassNameWithUppercase(in bytes: [UInt8], _ visitor: (ArraySlice<UInt8>, Bool) -> Void) {
        var i = 0
        let len = bytes.count
        while i < len {
            while i < len && StringUtil.isAsciiWhitespaceByte(bytes[i]) {
                i &+= 1
            }
            let start = i
            var hasUppercase = false
            while i < len && !StringUtil.isAsciiWhitespaceByte(bytes[i]) {
                let b = bytes[i]
                if !hasUppercase && b >= 65 && b <= 90 {
                    hasUppercase = true
                }
                i &+= 1
            }
            if start < i {
                visitor(bytes[start..<i], hasUppercase)
            }
        }
    }

    @inline(__always)
    private static func forEachClassNameWithUppercase(in bytes: ByteSlice, _ visitor: (ByteSlice, Bool) -> Void) {
        var i = 0
        let len = bytes.count
        while i < len {
            while i < len && StringUtil.isAsciiWhitespaceByte(bytes[i]) {
                i &+= 1
            }
            let start = i
            var hasUppercase = false
            while i < len && !StringUtil.isAsciiWhitespaceByte(bytes[i]) {
                let b = bytes[i]
                if !hasUppercase && b >= 65 && b <= 90 {
                    hasUppercase = true
                }
                i &+= 1
            }
            if start < i {
                visitor(bytes[start..<i], hasUppercase)
            }
        }
    }

    @inline(__always)
    private func ensureDynamicAttributeValueIndexKey(_ key: ByteSlice) {
        guard Element.dynamicAttributeValueIndexMaxKeys > 0,
              !Element.isHotAttributeKey(key) else {
            return
        }
        if dynamicAttributeValueIndexKeySet?.contains(key) == true {
            return
        }
        if dynamicAttributeValueIndexKeySet == nil {
            dynamicAttributeValueIndexKeySet = Set<ByteSlice>()
            dynamicAttributeValueIndexKeyOrder = []
        }
        dynamicAttributeValueIndexKeySet?.insert(key)
        dynamicAttributeValueIndexKeyOrder?.append(key)
        if let maxKeys = dynamicAttributeValueIndexKeyOrder?.count,
           maxKeys > Element.dynamicAttributeValueIndexMaxKeys {
            let overflow = maxKeys - Element.dynamicAttributeValueIndexMaxKeys
            if overflow > 0 {
                for _ in 0..<overflow {
                    if let removed = dynamicAttributeValueIndexKeyOrder?.removeFirst() {
                        dynamicAttributeValueIndexKeySet?.remove(removed)
                        normalizedAttributeValueIndex?.removeValue(forKey: removed)
                    }
                }
            }
        }
        if !isAttributeValueQueryIndexDirty, normalizedAttributeValueIndex != nil {
            // Incrementally index only the newly admitted key instead of discarding
            // and rebuilding all hot and dynamic attribute value maps.
            populateDynamicAttributeValueIndex(for: key)
        } else {
            isAttributeValueQueryIndexDirty = true
        }
    }

    private func populateDynamicAttributeValueIndex(for key: ByteSlice) {
        let keyBytes = key.toArray()
        var valueMap: [ByteSlice: [Weak<Element>]] = [:]
        if !isAttributeQueryIndexDirty, let attrIndex = normalizedAttributeNameIndex {
            if let candidates = attrIndex[key] {
                for weakEl in candidates {
                    guard let element = weakEl.value, let attrs = element.attributes else { continue }
                    if let rawValue = try? attrs.getIgnoreCaseSlice(key: keyBytes) {
                        let normalizedValue = StringUtil.lowercasedAttributeValue(rawValue.trim())
                        valueMap[normalizedValue, default: []].append(Weak(element))
                    }
                }
            }
        } else {
            traverseElementsDepthFirst { element in
                guard let attrs = element.attributes, attrs.hasKeyIgnoreCase(key: keyBytes) else { return }
                if let rawValue = try? attrs.getIgnoreCaseSlice(key: keyBytes) {
                    let normalizedValue = StringUtil.lowercasedAttributeValue(rawValue.trim())
                    valueMap[normalizedValue, default: []].append(Weak(element))
                }
            }
        }
        normalizedAttributeValueIndex?[key] = valueMap
    }

    @inline(__always)
    private func rebuildQueryIndexesCombined(
        needsTags: Bool,
        needsClasses: Bool,
        needsIds: Bool,
        needsAttributes: Bool,
        needsHotAttributes: Bool
    ) {
        DebugTrace.log("Element.rebuildQueryIndexesCombined: tags=\(needsTags) classes=\(needsClasses) ids=\(needsIds) attrs=\(needsAttributes) hot=\(needsHotAttributes)")
        var tagIndex: [ByteSlice: [Weak<Element>]] = [:]
        var classIndex: [ByteSlice: [Weak<Element>]] = [:]
        var idIndex: [ByteSlice: [Weak<Element>]] = [:]
        var attributeIndex: [ByteSlice: [Weak<Element>]] = [:]
        var hotAttributeIndex: [ByteSlice: [ByteSlice: [Weak<Element>]]] = [:]
        let dynamicKeys = dynamicAttributeValueIndexKeySet

        let childNodeCount = childNodeSize()
        if needsTags {
            tagIndex.reserveCapacity(childNodeCount * 4)
        }
        if needsClasses {
            classIndex.reserveCapacity(childNodeCount * 4)
        }
        if needsIds {
            idIndex.reserveCapacity(childNodeCount)
        }
        if needsAttributes {
            attributeIndex.reserveCapacity(childNodeCount * 4)
        }
        if needsHotAttributes {
            hotAttributeIndex.reserveCapacity(Element.hotAttributeIndexKeys.count + (dynamicKeys?.count ?? 0))
        }

        traverseElementsDepthFirst { element in
            DebugTrace.log("rebuildQueryIndexesCombined: visiting \(element.tagName())")
            if needsTags {
                let key = element.tagNameNormalSlice()
                tagIndex[key, default: []].append(Weak(element))
            }
            if needsClasses {
                DebugTrace.log("rebuildQueryIndexesCombined: classes for \(element.tagName())")
                if let attrs = element.attributes,
                   let classValue = try? attrs.getIgnoreCaseSlice(key: Element.classString),
                   !classValue.isEmpty {
                    Element.forEachClassNameWithUppercase(in: classValue) { className, hasUppercase in
                        let key = hasUppercase ? className.lowercased() : className
                        // One element may repeat a token (including case variants).
                        // Its tokens are visited together, so only the last entry
                        // needs checking; no per-element set or query dedup is needed.
                        if classIndex[key]?.last?.value !== element {
                            classIndex[key, default: []].append(Weak(element))
                        }
                    }
                }
            }
            if needsIds {
                DebugTrace.log("rebuildQueryIndexesCombined: ids for \(element.tagName())")
                if let attrs = element.attributes,
                   let idValue = try? attrs.getIgnoreCaseSlice(key: Element.idString),
                   !idValue.isEmpty {
                    idIndex[idValue, default: []].append(Weak(element))
                }
            }
            if needsAttributes || needsHotAttributes {
                DebugTrace.log("rebuildQueryIndexesCombined: attrs for \(element.tagName())")
                if let attrs = element.attributes {
                    attrs.forEachEffectiveAttribute { attr, key in
                        if needsAttributes {
                            attributeIndex[key, default: []].append(Weak(element))
                        }
                        if needsHotAttributes,
                           (Element.isHotAttributeKey(key) || (dynamicKeys?.contains(key) ?? false)) {
                            let value = attr.lowerTrimmedValueSlice()
                            hotAttributeIndex[key, default: [:]][value, default: []].append(Weak(element))
                        }
                    }
                }
            }
        }

        if needsTags {
            normalizedTagNameIndex = tagIndex
            isTagQueryIndexDirty = false
            tagQueryIndexIsComplete = true
        }
        if needsClasses {
            normalizedClassNameIndex = classIndex
            isClassQueryIndexDirty = false
        }
        if needsIds {
            normalizedIdIndex = idIndex
            isIdQueryIndexDirty = false
        }
        if needsAttributes {
            normalizedAttributeNameIndex = attributeIndex
            isAttributeQueryIndexDirty = false
        }
        if needsHotAttributes {
            normalizedAttributeValueIndex = hotAttributeIndex
            isAttributeValueQueryIndexDirty = false
        }
    }
    
    @usableFromInline
    @inline(__always)
    func rebuildQueryIndexesForAllTags() {
        let needsClasses = isClassQueryIndexDirty || normalizedClassNameIndex == nil
        let needsIds = isIdQueryIndexDirty || normalizedIdIndex == nil
        let needsAttributes = isAttributeQueryIndexDirty || normalizedAttributeNameIndex == nil
        let needsHotAttributes = isAttributeValueQueryIndexDirty || normalizedAttributeValueIndex == nil
        let combinedCount = 1 +
            (needsClasses ? 1 : 0) +
            (needsIds ? 1 : 0) +
            (needsAttributes ? 1 : 0) +
            (needsHotAttributes ? 1 : 0)
        if combinedCount > 1 {
            rebuildQueryIndexesCombined(
                needsTags: true,
                needsClasses: needsClasses,
                needsIds: needsIds,
                needsAttributes: needsAttributes,
                needsHotAttributes: needsHotAttributes
            )
            return
        }
        /// Index build is depth‑first to preserve document order.
        var newIndex: [ByteSlice: [Weak<Element>]] = [:]
        
        let childNodeCount = childNodeSize()
        newIndex.reserveCapacity(childNodeCount * 4)
        
        traverseElementsDepthFirst { element in
            let key = element.tagNameNormalSlice()
            newIndex[key, default: []].append(Weak(element))
        }
        
        normalizedTagNameIndex = newIndex
        isTagQueryIndexDirty = false
        tagQueryIndexIsComplete = true
    }

    @usableFromInline
    @inline(__always)
    func tagQueryIndexForKey(_ key: ByteSlice) -> [Weak<Element>] {
        if isTagQueryIndexDirty {
            normalizedTagNameIndex = nil
            isTagQueryIndexDirty = false
            tagQueryIndexIsComplete = false
        }
        if let existing = normalizedTagNameIndex?[key] {
            return existing
        }
        if tagQueryIndexIsComplete {
            return []
        }
        if (normalizedTagNameIndex?.count ?? 0) >= 3 {
            rebuildQueryIndexesForAllTags()
            return normalizedTagNameIndex?[key] ?? []
        }
        if normalizedTagNameIndex == nil {
            normalizedTagNameIndex = [:]
        }
        var matches: [Weak<Element>] = []
        let childNodeCount = childNodeSize()
        matches.reserveCapacity(max(4, childNodeCount / 8))
        traverseElementsDepthFirst { element in
            if element.tagNameNormalSlice() == key {
                matches.append(Weak(element))
            }
        }
        normalizedTagNameIndex?[key] = matches
        return matches
    }

    @inline(__always)
    func tagQueryIndexForKey(_ key: [UInt8]) -> [Weak<Element>] {
        return tagQueryIndexForKey(ByteSlice.fromArray(key))
    }
    
    @usableFromInline
    @inline(__always)
    func rebuildQueryIndexesForAllClasses() {
        let needsIds = isIdQueryIndexDirty || normalizedIdIndex == nil
        let needsAttributes = isAttributeQueryIndexDirty || normalizedAttributeNameIndex == nil
        let needsHotAttributes = isAttributeValueQueryIndexDirty || normalizedAttributeValueIndex == nil
        let combinedCount = 1 +
            (needsIds ? 1 : 0) +
            (needsAttributes ? 1 : 0) +
            (needsHotAttributes ? 1 : 0)
        if combinedCount > 1 {
            DebugTrace.log("Element.rebuildQueryIndexesForAllClasses: combined rebuild")
            rebuildQueryIndexesCombined(
                needsTags: false,
                needsClasses: true,
                needsIds: needsIds,
                needsAttributes: needsAttributes,
                needsHotAttributes: needsHotAttributes
            )
            return
        }
        DebugTrace.log("Element.rebuildQueryIndexesForAllClasses: solo rebuild")
        /// Index build is depth‑first to preserve document order.
        var newIndex: [ByteSlice: [Weak<Element>]] = [:]
        let childNodeCount = childNodeSize()
        newIndex.reserveCapacity(childNodeCount * 4)

        traverseElementsDepthFirst { element in
            if let attrs = element.attributes,
               let classValue = try? attrs.getIgnoreCaseSlice(key: Element.classString),
               !classValue.isEmpty {
                Element.forEachClassNameWithUppercase(in: classValue) { className, hasUppercase in
                    let key = hasUppercase ? className.lowercased() : className
                    if newIndex[key]?.last?.value !== element {
                        newIndex[key, default: []].append(Weak(element))
                    }
                }
            }
        }
        normalizedClassNameIndex = newIndex
        isClassQueryIndexDirty = false
    }
    
    @usableFromInline
    @inline(__always)
    func rebuildQueryIndexesForAllIds() {
        let needsClasses = isClassQueryIndexDirty || normalizedClassNameIndex == nil
        let needsAttributes = isAttributeQueryIndexDirty || normalizedAttributeNameIndex == nil
        let needsHotAttributes = isAttributeValueQueryIndexDirty || normalizedAttributeValueIndex == nil
        let combinedCount = 1 +
            (needsClasses ? 1 : 0) +
            (needsAttributes ? 1 : 0) +
            (needsHotAttributes ? 1 : 0)
        if combinedCount > 1 {
            rebuildQueryIndexesCombined(
                needsTags: false,
                needsClasses: needsClasses,
                needsIds: true,
                needsAttributes: needsAttributes,
                needsHotAttributes: needsHotAttributes
            )
            return
        }
        /// Index build is depth‑first to preserve document order.
        var newIndex: [ByteSlice: [Weak<Element>]] = [:]
        
        let childNodeCount = childNodeSize()
        newIndex.reserveCapacity(childNodeCount)
        
        traverseElementsDepthFirst { element in
            if let attrs = element.attributes {
                if let idValue = try? attrs.getIgnoreCaseSlice(key: Element.idString), !idValue.isEmpty {
                    newIndex[idValue, default: []].append(Weak(element))
                }
            }
        }
        
        normalizedIdIndex = newIndex
        isIdQueryIndexDirty = false
    }
    
    @usableFromInline
    @inline(__always)
    func rebuildQueryIndexesForAllAttributes() {
        let needsClasses = isClassQueryIndexDirty || normalizedClassNameIndex == nil
        let needsIds = isIdQueryIndexDirty || normalizedIdIndex == nil
        let needsHotAttributes = isAttributeValueQueryIndexDirty || normalizedAttributeValueIndex == nil
        let combinedCount = 1 +
            (needsClasses ? 1 : 0) +
            (needsIds ? 1 : 0) +
            (needsHotAttributes ? 1 : 0)
        if combinedCount > 1 {
            rebuildQueryIndexesCombined(
                needsTags: false,
                needsClasses: needsClasses,
                needsIds: needsIds,
                needsAttributes: true,
                needsHotAttributes: needsHotAttributes
            )
            return
        }
        /// Index build is depth‑first to preserve document order.
        var newIndex: [ByteSlice: [Weak<Element>]] = [:]
        
        let childNodeCount = childNodeSize()
        newIndex.reserveCapacity(childNodeCount * 4)
        
        traverseElementsDepthFirst { element in
            if let attrs = element.attributes {
                attrs.forEachEffectiveAttribute { attr, key in
                    newIndex[key, default: []].append(Weak(element))
                }
            }
        }
        
        normalizedAttributeNameIndex = newIndex
        isAttributeQueryIndexDirty = false
    }

    
    @usableFromInline
    @inline(__always)
    func rebuildQueryIndexesForHotAttributes() {
        let needsClasses = isClassQueryIndexDirty || normalizedClassNameIndex == nil
        let needsIds = isIdQueryIndexDirty || normalizedIdIndex == nil
        let needsAttributes = isAttributeQueryIndexDirty || normalizedAttributeNameIndex == nil
        let combinedCount = 1 +
            (needsClasses ? 1 : 0) +
            (needsIds ? 1 : 0) +
            (needsAttributes ? 1 : 0)
        if combinedCount > 1 {
            rebuildQueryIndexesCombined(
                needsTags: false,
                needsClasses: needsClasses,
                needsIds: needsIds,
                needsAttributes: needsAttributes,
                needsHotAttributes: true
            )
            return
        }
        /// Index build is depth‑first to preserve document order for stable selector results.
        var newIndex: [ByteSlice: [ByteSlice: [Weak<Element>]]] = [:]
        let dynamicKeys = dynamicAttributeValueIndexKeySet
        newIndex.reserveCapacity(Element.hotAttributeIndexKeys.count + (dynamicKeys?.count ?? 0))
        traverseElementsDepthFirst { element in
            if let attrs = element.attributes {
                attrs.forEachEffectiveAttribute { attr, key in
                    guard Element.isHotAttributeKey(key) || (dynamicKeys?.contains(key) ?? false) else { return }
                    let value = attr.lowerTrimmedValueSlice()
                    newIndex[key, default: [:]][value, default: []].append(Weak(element))
                }
            }
        }
        
        normalizedAttributeValueIndex = newIndex
        isAttributeValueQueryIndexDirty = false
    }
    
    @inlinable
    func rebuildQueryIndexesForThisNodeOnly() {
        normalizedTagNameIndex = nil
        tagQueryIndexIsComplete = false
        normalizedClassNameIndex = nil
        normalizedIdIndex = nil
        normalizedAttributeNameIndex = nil
        normalizedAttributeValueIndex = nil
        markTagQueryIndexDirty()
        markClassQueryIndexDirty()
        markIdQueryIndexDirty()
        markAttributeQueryIndexDirty()
        markAttributeValueQueryIndexDirty()
    }
}
