//
//  Document.swift
//  SwifSoup
//
//  Created by Nabil Chatbi on 29/09/16.
//

import Foundation

@usableFromInline
internal final class SourceBuffer {
    @usableFromInline
    let bytes: [UInt8]
    @usableFromInline
    let storage: ByteStorage
    // A moved node keeps its original source, even when its new owner uses a
    // different parsing syntax. Validate reuse against this immutable provenance.
    @usableFromInline
    let parsedAsXml: Bool
    
    @usableFromInline
    init(_ bytes: [UInt8], parsedAsXml: Bool) {
        self.bytes = bytes
        self.storage = ByteStorage(array: bytes)
        self.parsedAsXml = parsedAsXml
    }
}

open class Document: Element {
    public enum QuirksMode {
        case noQuirks, quirks, limitedQuirks
    }

    private var _outputSettings: OutputSettings  = OutputSettings()
    private var _quirksMode: Document.QuirksMode = QuirksMode.noQuirks
    private let _location: [UInt8]
    private var updateMetaCharset: Bool = false
    
    @usableFromInline
    internal var parsedAsXml: Bool = false
    /// True while a parser is bulk-appending directly into this document.
    @usableFromInline
    internal var isBulkBuilding: Bool = false
    internal var fragmentParseSettings: ParseSettings = .htmlDefault
    
    @usableFromInline
    internal var dirtySourceRoots: [ObjectIdentifier: Weak<Node>] = [:]
    private var dirtySourceRootsCleanupThreshold: Int = 64
    private let shellCacheLock = Mutex()
    private weak var cachedHeadElement: Element? = nil
    private var isHeadCacheValid: Bool = false
    private weak var cachedBodyElement: Element? = nil
    private var isBodyCacheValid: Bool = false

    // Parent pointers may change before the child lists do. Wait until the
    // next URL or cached selector read to look up bases in final tree order.
    internal var needsHTMLBaseRefresh = false

    deinit {
        // Retained descendants lose their document link during Node teardown.
        refreshHTMLBaseIfNeeded()
    }

    internal func resolvedHTMLBase(_ element: Element) -> [UInt8] {
        let fallback = _location.trim()
        guard let value = element.attrSlice(UTF8Arrays.href) else { return fallback }
        let href = StringUtil.strippingIgnoredURLCharacters(String(decoding: value, as: UTF8.self))
        let url = StringUtil.resolve(String(decoding: fallback, as: UTF8.self), relUrl: href)
        guard let scheme = URL(string: url)?.scheme?.lowercased(),
              scheme != "data", scheme != "javascript" else { return fallback }
        return url.utf8Array
    }

    internal func refreshHTMLBaseIfNeeded() {
        guard needsHTMLBaseRefresh, !isBulkBuilding else { return }
        needsHTMLBaseRefresh = false
        guard !parsedAsXml, !hasExplicitBaseUri else { return }
        let bases = tagQueryIndexForKey(UTF8Arrays.base)
        if bases.isEmpty && baseUri == _location.trim() { return }
        for reference in bases {
            guard let base = reference.value, base.isHTMLBase,
                  base.hasAttr(UTF8Arrays.href), !base.isInsideHTMLTemplate else { continue }
            applyHTMLBase(resolvedHTMLBase(base))
            return
        }
        applyHTMLBase(_location.trim())
    }

    internal func applyHTMLBase(_ uri: [UInt8], to subtree: Node? = nil) {
        let fallback = _location.trim()
        var pending: [Node] = [subtree ?? self]
        while let node = pending.popLast() {
            guard !node.hasExplicitBaseUri else { continue }
            let element = node as? Element
            node.baseUri = element?.isHTMLBase == true ? fallback : uri
            element?.invalidateSelectorResultCache()
            pending.append(contentsOf: node.childNodes)
        }
    }

    @inline(__always)
    internal func invalidateShellElementCache() {
        shellCacheLock.lock()
        isHeadCacheValid = false
        cachedHeadElement = nil
        isBodyCacheValid = false
        cachedBodyElement = nil
        shellCacheLock.unlock()
    }



    /**
     Create a new, empty Document.
     - parameter baseUri: base URI of document
     - seealso: ``SwiftSoup/parse(_:)-(Data)``, ``createShell(_:)-([UInt8])``
     */
    public init(_ baseUri: [UInt8]) {
        _location = baseUri
        super.init(try! Tag.valueOf(UTF8Arrays.hashRoot, ParseSettings.htmlDefault), baseUri)
    }
    
    public init(_ baseUri: String) {
        _location = baseUri.utf8Array
        super.init(try! Tag.valueOf(UTF8Arrays.hashRoot, ParseSettings.htmlDefault), _location)
    }


    /**
     Create a valid, empty shell of a document, suitable for adding more elements to.
     - parameter baseUri: baseUri of document
     - returns: document with html, head, and body elements.
     */
    static public func createShell(_ baseUri: String) -> Document {
        createShell(baseUri.utf8Array)
    }
    
    static public func createShell(_ baseUri: [UInt8]) -> Document {
        let doc: Document = Document(baseUri)
        let htmlTag = Tag.valueOfTagId(.html) ?? (try! Tag.valueOf(UTF8Arrays.html))
        let headTag = Tag.valueOfTagId(.head) ?? (try! Tag.valueOf(UTF8Arrays.head))
        let bodyTag = Tag.valueOfTagId(.body) ?? (try! Tag.valueOf(UTF8Arrays.body))

        let html = Element(htmlTag, baseUri, skipChildReserve: true)
        let head = Element(headTag, baseUri, skipChildReserve: true)
        let body = Element(bodyTag, baseUri, skipChildReserve: true)

        html.childNodes = [head, body]
        head.setParentNodeBulk(html)
        head.setSiblingIndex(0)
        body.setParentNodeBulk(html)
        body.setSiblingIndex(1)

        doc.childNodes = [html]
        html.setParentNodeBulk(doc)
        html.setSiblingIndex(0)
        
        return doc
    }

    /**
     Get the URL this Document was parsed from. If the starting URL is a redirect,
     this will return the final URL from which the document was served from.
     - returns: location
     */
    public func location() -> String {
        return String(decoding: _location, as: UTF8.self)
    }

    /**
     Accessor to the document's `head` element.
     - returns: `head`
     */
    public func head() -> Element? {
        if !isBulkBuilding {
            shellCacheLock.lock()
            if isHeadCacheValid {
                let cached = cachedHeadElement
                shellCacheLock.unlock()
                return cached
            }
            shellCacheLock.unlock()
            let found = findFirstElementByTagName(UTF8Arrays.head, self)
            shellCacheLock.lock()
            cachedHeadElement = found
            isHeadCacheValid = true
            shellCacheLock.unlock()
            return found
        }
        return findFirstElementByTagName(UTF8Arrays.head, self)
    }

    /**
     Accessor to the document's `body` element.
     - returns: `body`
     */
    public func body() -> Element? {
        if !isBulkBuilding {
            shellCacheLock.lock()
            if isBodyCacheValid {
                let cached = cachedBodyElement
                shellCacheLock.unlock()
                return cached
            }
            shellCacheLock.unlock()
            let found = findFirstElementByTagName(UTF8Arrays.body, self)
            shellCacheLock.lock()
            cachedBodyElement = found
            isBodyCacheValid = true
            shellCacheLock.unlock()
            return found
        }
        return findFirstElementByTagName(UTF8Arrays.body, self)
    }

    /**
     Get the string contents of the document's `title` element.
     - returns: Trimmed title, or empty string if none set.
     */
    public func title()throws->String {
        // title is a preserve whitespace tag (for document output), but normalised here
        let titleEl = try htmlTitleElement()
        return titleEl != nil ? try StringUtil.normaliseWhitespace(titleEl!.text()).trim() : ""
    }

    /**
     Set the document's `title` element. Updates the existing element, or adds `title` to `head` if
     not present
     - parameter title: string to set as title
     */
    public func title(_ title: String)throws {
        let titleEl = try htmlTitleElement()
        if (titleEl == nil) { // add to head
            try head()?.appendElement("title").text(title)
        } else {
            try titleEl?.text(title)
        }
    }

    /// Find the first HTML title in document order, excluding foreign namesakes.
    private func htmlTitleElement() throws -> Element? {
        try getElementsByTag(UTF8Arrays.title).array().first {
            $0.namespace() == .html && $0.tagNameNormal() == "title"
        }
    }

    /**
     Create a new Element, with this document's base uri. Does not make the new element a child of this document.
     - parameter tagName: element tag name (e.g. `a`)
     - returns: new element
     */
    public func createElement(_ tagName: String) throws -> Element {
        let element = try Element(Tag.valueOf(tagName.utf8Array, ParseSettings.preserveCase), self.getBaseUriUTF8())
        element.usesXMLAttributeNames = parsedAsXml
        return element
    }

    /**
     Normalise the document. This happens after the parse phase so generally does not need to be called.
     Moves any text content that is not in the body element into the body.
     - returns: this document after normalisation
     */
    @discardableResult
    public func normalise() throws -> Document {
        var htmlE: Element? = findFirstElementByTagName(UTF8Arrays.html, self)
        if (htmlE == nil) {
            htmlE = try appendElement(UTF8Arrays.html)
        }
        let htmlEl: Element = htmlE!

        if (head() == nil) {
            try htmlEl.prependElement(UTF8Arrays.head)
        }
        if (body() == nil) {
            try htmlEl.appendElement(UTF8Arrays.body)
        }

        // pull text nodes out of root, html, and head els, and push into body. non-text nodes are already taken care
        // of. do in inverse order to maintain text order.
        try normaliseTextNodes(head()!)
        try normaliseTextNodes(htmlEl)
        try normaliseTextNodes(self)

        try normaliseStructure(UTF8Arrays.head, htmlEl)
        try normaliseStructure(UTF8Arrays.body, htmlEl)

        try ensureMetaCharsetElement()

        return self
    }

    // does not recurse.
    private func normaliseTextNodes(_ element: Element) throws {
        var toMove: [Node] = []
        for node: Node in element.childNodes {
            if let tn = (node as? TextNode), !tn.isBlank() {
                toMove.append(tn)
            }
        }
        guard !toMove.isEmpty else { return }
        guard let bodyEl = body() else {
            for node in toMove.reversed() {
                try element.removeChild(node)
            }
            return
        }
        var prependBatch: [Node] = []
        prependBatch.reserveCapacity(toMove.count * 2)
        for node in toMove {
            prependBatch.append(node)
            prependBatch.append(TextNode(UTF8Arrays.whitespace, []))
        }
        try bodyEl.addChildren(0, prependBatch)
    }

    // merge multiple <head> or <body> contents into one, delete the remainder, and ensure they are owned by <html>
    private func normaliseStructure(_ tag: [UInt8], _ htmlEl: Element) throws {
        // In HTML documents, same-named elements inside SVG/MathML are not
        // duplicate document structure. XML documents retain name-based
        // normalization because they do not use HTML namespaces.
        let elements = Elements(try self.getElementsByTag(tag).array().filter {
            parsedAsXml || $0.namespace() == .html
        })
        guard let master = elements.first() else { return }
        if (elements.size() > 1) { // dupes, move contents to master
            var toMove: Array<Node> = Array<Node>()
            for i in 1..<elements.size() {
                let dupe: Node = elements.get(i)
                for node: Node in dupe.childNodes {
                    toMove.append(node)
                }
                try dupe.remove()
            }

            if !toMove.isEmpty {
                try master.addChildren(toMove)
            }
        }
        // ensure parented by <html>
        if !(master.parent()?.equals(htmlEl) ?? false) {
            try htmlEl.appendChild(master) // includes remove()
        }
    }

    // fast method to get first by tag name, used for html, head, body finders
    private func findFirstElementByTagName(_ tag: [UInt8], _ node: Node) -> Element? {
        if node.nodeNameUTF8() == tag {
            if let element = node as? Element {
                if parsedAsXml || element.namespace() == .html {
                    return element
                }
            } else {
                return nil
            }
        }
        var pending: [ArraySlice<Node>]? = nil
        var slice = node.childNodes[...]
        while true {
            while let current = slice.first {
                slice.removeFirst()
                if current.nodeNameUTF8() == tag {
                    if let element = current as? Element {
                        if parsedAsXml || element.namespace() == .html {
                            return element
                        }
                    } else {
                        // Preserve the recursive implementation: a matching non-element
                        // node ends this branch instead of searching its children.
                        continue
                    }
                }
                let children = current.childNodes
                if !children.isEmpty {
                    if !slice.isEmpty {
                        if pending == nil { pending = [slice] } else { pending!.append(slice) }
                    }
                    slice = children[...]
                }
            }
            guard let next = pending?.popLast() else {
                return nil
            }
            slice = next
        }
    }

    @inline(__always)
    open override func outerHtml() throws -> String {
        return try super.html() // no outer wrapper tag
    }
    
    @inline(__always)
    private func estimatedDocumentOuterHtmlCapacity() -> Int {
        if let sourceCount = sourceBuffer?.bytes.count, sourceCount > 0 {
            return min(max(1024, sourceCount), 8_388_608)
        }

        var estimated = 0
        for child in childNodes {
            estimated += child.estimatedOuterHtmlCapacity()
            if estimated >= 8_388_608 {
                return 8_388_608
            }
        }
        return max(1024, estimated)
    }

    /// Serializes this document to UTF-8 using SwiftSoup's normal source-reuse behavior.
    ///
    /// This is the recommended serializer for almost all callers. It automatically
    /// preserves eligible parsed source text and rebuilds modified nodes as needed.
    /// The source-reuse variants below are specialized performance-tuning tools for
    /// measured dense-mutation workloads.
    @inline(__always)
    open func outerHtmlUTF8() throws -> [UInt8] {
        if let patched = try patchedOuterHtmlUTF8() {
            return patched
        }
        let accum = StringBuilder.acquire(estimatedDocumentOuterHtmlCapacity())
        defer { StringBuilder.release(accum) }
        for node in childNodes {
            try node.outerHtml(accum)
        }
        return Array(getOutputSettings().prettyPrint() ? accum.buffer.trim() : accum.buffer)
    }

    // MARK: - Advanced serialization performance tuning

    /// Serializes without reusing any parsed source text.
    ///
    /// This is an advanced performance-tuning API. Most callers should use
    /// ``outerHtmlUTF8()``. Disabling source reuse can be faster after dense
    /// mutations, but is usually slower for clean or sparsely modified documents.
    /// Benchmark your representative workload before using it.
    ///
    /// Because every node is serialized again, the output is normalized according
    /// to the document's output settings instead of preserving source formatting.
    @inline(__always)
    open func outerHtmlUTF8WithoutSourceReuse() throws -> [UInt8] {
        let accum = StringBuilder.acquire(estimatedDocumentOuterHtmlCapacity())
        defer { StringBuilder.release(accum) }
        let outputSettings = getOutputSettings()
        for node in childNodes {
            try node.outerHtmlFastWithoutSourceReuse(accum, 0, outputSettings)
        }
        return Array(outputSettings.prettyPrint() ? accum.buffer.trim() : accum.buffer)
    }

    /// Serializes the body without source reuse while allowing unchanged nodes
    /// outside the body to reuse parsed source text.
    ///
    /// This is an advanced performance-tuning API for HTML documents with dense
    /// body mutations and a mostly unchanged document shell. Most callers should
    /// use ``outerHtmlUTF8()``. Benchmark your representative workload before
    /// choosing this policy.
    ///
    /// If the document does not have exactly one top-level `html` element containing
    /// exactly one `body` element, this safely falls back to
    /// ``outerHtmlUTF8WithoutSourceReuse()``.
    @inline(__always)
    open func outerHtmlUTF8ReusingSourceOutsideBody() throws -> [UInt8] {
        guard let body = uniqueHTMLBody() else {
            return try outerHtmlUTF8WithoutSourceReuse()
        }
        return try outerHtmlUTF8ReusingSourceOutsideBody(body, contents: .serializeBodyTree)
    }

    /// Inserts already-serialized UTF-8 body contents while allowing unchanged
    /// nodes outside the body to reuse parsed source text.
    ///
    /// This is a specialized performance-tuning API for callers that already have
    /// the final body bytes. Most callers should use ``outerHtmlUTF8()`` instead.
    /// The supplied bytes are raw inner HTML; they are not parsed or escaped. The
    /// document must have exactly one top-level `html` element containing exactly
    /// one `body` element.
    @inline(__always)
    open func outerHtmlUTF8ReusingSourceOutsideBody(
        preSerializedBodyContents bodyInnerHTMLUTF8: [UInt8]
    ) throws -> [UInt8] {
        guard let body = uniqueHTMLBody() else {
            throw Exception.Error(
                type: .IllegalArgumentException,
                Message: "Replacing body contents requires one unambiguous html/body structure"
            )
        }
        return try outerHtmlUTF8ReusingSourceOutsideBody(body, contents: .serialized(bodyInnerHTMLUTF8))
    }

    private enum BodyContentsForSerialization {
        case serializeBodyTree
        case serialized([UInt8])
    }

    private struct UniqueHTMLBody {
        let html: Element
        let htmlIndex: Int
        let body: Element
        let bodyIndex: Int
    }

    private struct IndexedElement {
        let element: Element
        let index: Int
    }

    private func uniqueDirectElement(named tagName: [UInt8], in nodes: [Node]) -> IndexedElement? {
        var match: IndexedElement?
        for (index, node) in nodes.enumerated() {
            guard let element = node as? Element,
                  element.tagNameUTF8() == tagName else {
                continue
            }
            guard match == nil else {
                return nil
            }
            match = IndexedElement(element: element, index: index)
        }
        return match
    }

    /// Returns the single body that can be replaced without changing document
    /// structure. Ambiguous or non-HTML documents deliberately return `nil`.
    private func uniqueHTMLBody() -> UniqueHTMLBody? {
        guard let html = uniqueDirectElement(named: UTF8Arrays.html, in: childNodes),
              let body = uniqueDirectElement(named: UTF8Arrays.body, in: html.element.getChildNodes()) else {
            return nil
        }
        return UniqueHTMLBody(
            html: html.element,
            htmlIndex: html.index,
            body: body.element,
            bodyIndex: body.index
        )
    }

    private func outerHtmlUTF8ReusingSourceOutsideBody(
        _ location: UniqueHTMLBody,
        contents bodyContents: BodyContentsForSerialization
    ) throws -> [UInt8] {
        let htmlChildren = location.html.getChildNodes()
        let outputSettings = getOutputSettings()
        let replacementByteCount: Int
        switch bodyContents {
        case .serializeBodyTree:
            replacementByteCount = 0
        case .serialized(let bytes):
            replacementByteCount = bytes.count
        }
        let capacity = estimatedDocumentOuterHtmlCapacity() + replacementByteCount
        let accum = StringBuilder.acquire(capacity)
        defer { StringBuilder.release(accum) }

        for index in childNodes.indices {
            let node = childNodes[index]
            guard index == location.htmlIndex else {
                try node.outerHtmlFast(accum, 0, outputSettings, allowRawSource: true)
                continue
            }

            try location.html.outerHtmlHead(accum, 0, outputSettings)
            for childIndex in htmlChildren.indices where childIndex < location.bodyIndex {
                try htmlChildren[childIndex].outerHtmlFast(
                    accum,
                    1,
                    outputSettings,
                    allowRawSource: true
                )
            }

            try location.body.outerHtmlHead(accum, 1, outputSettings)
            switch bodyContents {
            case .serialized(let bytes):
                accum.append(bytes)
            case .serializeBodyTree:
                let bodyChildren = location.body.getChildNodes()
                if bodyChildren.count == 1, let rawBody = bodyChildren.first as? DataNode {
                    accum.append(rawBody.getWholeDataUTF8())
                } else {
                    for child in bodyChildren {
                        try child.outerHtmlFastWithoutSourceReuse(accum, 2, outputSettings)
                    }
                }
            }
            location.body.outerHtmlTail(accum, 1, outputSettings)

            for childIndex in htmlChildren.indices where childIndex > location.bodyIndex {
                try htmlChildren[childIndex].outerHtmlFast(
                    accum,
                    1,
                    outputSettings,
                    allowRawSource: true
                )
            }
            location.html.outerHtmlTail(accum, 0, outputSettings)
        }
        return Array(outputSettings.prettyPrint() ? accum.buffer.trim() : accum.buffer)
    }

    /**
     Set the text of the `body` of this document. Any existing nodes within the body will be cleared.
     - parameter text: unencoded text
     - returns: this document
     */
    @discardableResult
    @inline(__always)
    public override func text(_ text: String) throws -> Element {
        try body()?.text(text) // overridden to not nuke doc structure
        return self
    }

    @inline(__always)
    public override func nodeNameUTF8() -> [UInt8] {
        return nodeName().utf8Array
    }
    
    @inline(__always)
    public override func nodeName() -> String {
        return "#document"
    }

    /**
     Sets the charset used in this document. This method is equivalent
     to ``OutputSettings/charset(_:)`` but in addition it updates the
     charset / encoding element within the document.
     
     This enables ``updateMetaCharsetElement(_:)`` meta charset update.
     
     If there's no element with charset / encoding information yet it will
     be created. Obsolete charset / encoding definitions are removed!
     
     **Elements used:**
     
     * **HTML:** `<meta charset="CHARSET">`
     * **XML:**: `<?xml version="1.0" encoding="CHARSET">`
     
     - parameter charset: Charset
     - seealso: ``updateMetaCharsetElement(_:)``, ``OutputSettings/charset(_:)``
     */
    public func charset(_ charset: String.Encoding)throws {
        updateMetaCharsetElement(true)
        _outputSettings.charset(charset)
        try ensureMetaCharsetElement()
    }

    /**
     Returns the charset used in this document. This method is equivalent
     to ``OutputSettings/charset()``.
     
     - returns: Current Charset
     */
    @inline(__always)
    public func charset() -> String.Encoding {
        return _outputSettings.charset()
    }

    /**
     Sets whether the element with charset information in this document is
     updated on changes through ``charset(_:)`` or not.
     
     If set to `false` (default) there are no elements modified.
     
     - parameter update: If `true` the element updated on charset
     changes, `false` if not
     */
    @inline(__always)
    public func updateMetaCharsetElement(_ update: Bool) {
        self.updateMetaCharset = update
    }

    /**
     Returns whether the element with charset information in this document is
     updated on changes through ``charset(_:)`` or not.
     
     - returns: Returns `e` if the element is updated on charset
     changes, `e` if not
     */
    @inline(__always)
    public func updateMetaCharsetElement() -> Bool {
        return updateMetaCharset
    }

    /**
     Ensures a meta charset (HTML) or XML declaration (XML) with the current
     encoding used. This only applies with ``updateMetaCharsetElement(_:)``
     set to `e`, otherwise this method does nothing.
     
     An existing element gets updated with the current charset.
     If there's no element yet it will be inserted.
     Obsolete elements are removed.
     
     **Elements used:**
     
     * **HTML:** `<meta charset="CHARSET">`
     * **XML:** `<?xml version="1.0" encoding="CHARSET">`
     */
    private func ensureMetaCharsetElement() throws {
        if (updateMetaCharset) {
            let syntax: OutputSettings.Syntax = outputSettings().syntax()

            if (syntax == OutputSettings.Syntax.html) {
                func isDocumentMetadata(_ element: Element) -> Bool {
                    element.namespace() == .html && !element.parents().array().contains {
                        $0.namespace() == .html && $0.tagNameNormal() == "template"
                    }
                }

                let metaCharset = try select("meta[charset]").array().first(where: isDocumentMetadata)

                if (metaCharset != nil) {
                    try metaCharset?.attr("charset", charset().displayName())
                } else {
                    let head: Element? = self.head()

                    if (head != nil) {
                        try head?.appendElement("meta").attr("charset", charset().displayName())
                    }
                }

                // Remove obsolete elements
                for element in try select("meta[name=charset]").array().filter(isDocumentMetadata) {
                    try element.remove()
                }

            } else if (syntax == OutputSettings.Syntax.xml) {
                let node = getChildNodes().first

                if let decl = (node as? XmlDeclaration) {

                    if (decl.name()=="xml") {
                        try decl.attr("encoding".utf8Array, charset().displayName().utf8Array)

                        if try decl.attr("version".utf8Array).isEmpty {
                            try decl.attr("version".utf8Array, "1.0".utf8Array)
                        }
                    } else {
                        try Validate.notNull(obj: baseUri)
                        let decl = XmlDeclaration("xml".utf8Array, baseUri!, false)
                        try decl.attr("version".utf8Array, "1.0".utf8Array)
                        try decl.attr("encoding".utf8Array, charset().displayName().utf8Array)

                        try prependChild(decl)
                    }
                } else {
                    try Validate.notNull(obj: baseUri)
                    let decl = XmlDeclaration("xml".utf8Array, baseUri!, false)
                    try decl.attr("version".utf8Array, "1.0".utf8Array)
                    try decl.attr("encoding".utf8Array, charset().displayName().utf8Array)

                    try prependChild(decl)
                }
            }
        }
    }

    /**
     Get the document's current output settings.
     - returns: the document's current output settings.
     */
    @inline(__always)
    public func outputSettings() -> OutputSettings {
    return _outputSettings
    }

    /**
     Set the document's output settings.
     - parameter outputSettings: new output settings.
     - returns: this document, for chaining.
     */
    @discardableResult
    @inline(__always)
    public func outputSettings(_ outputSettings: OutputSettings) -> Document {
        self._outputSettings = outputSettings
        return self
    }

    @usableFromInline
    internal func sourcePatches() throws -> [SourcePatch] {
        guard sourceBuffer != nil else { return [] }
        let roots = currentDirtySourceRoots()
        guard !roots.isEmpty || sourceRangeDirty else {
            return []
        }
        let out = (_outputSettings.copy() as! OutputSettings).prettyPrint(pretty: false)
        var patches: [SourcePatch] = []
        let sourceCount = sourceBuffer?.bytes.count ?? 0

        func collect(_ startNode: Node) {
            var stack: [(Node, Bool)] = [(startNode, false)]
            while let (node, ancestorDirty) = stack.popLast() {
                let nodeDirty = node.sourceRangeDirty
                if nodeDirty && !ancestorDirty,
                   node.sourceRangeIsComplete,
                   let range = node.sourceRange,
                   range.isValid,
                   range.end <= sourceCount {
                    if let replacement = try? node.outerHtmlUTF8Internal(out, allowRawSource: false) {
                        patches.append(SourcePatch(range: range, replacement: replacement))
                        continue
                    }
                }
                let hasOwnRange = node.sourceRangeIsComplete && node.sourceRange != nil
                let childAncestorDirty = ancestorDirty || (nodeDirty && hasOwnRange)
                if node.hasChildNodes() {
                    for child in node.childNodes.reversed() {
                        stack.append((child, childAncestorDirty))
                    }
                }
            }
        }

        if roots.isEmpty {
            collect(self)
        } else {
            for root in roots {
                collect(root)
            }
        }
        if patches.count > 1 {
            patches.sort { $0.range.start < $1.range.start }
        }
        return patches
    }

    @usableFromInline
    internal func registerDirtySourceRoot(_ node: Node) {
        // Editing initial text can change the extra newline emitted by the
        // start tag. A text-only patch would bypass that serialization rule.
        if node is TextNode, let parent = node.parentNode as? Element,
           parent.consumesInitialLineFeed, parent.childNodes.first === node, !parsedAsXml {
            registerDirtySourceRoot(parent)
            return
        }
        let identifier = ObjectIdentifier(node)
        if let registered = dirtySourceRoots[identifier]?.value,
           registered === node,
           registered.sourceRangeDirty {
            return
        }

        if node === self {
            dirtySourceRoots = [identifier: Weak(self)]
            dirtySourceRootsCleanupThreshold = 64
            return
        }

        let selfIdentifier = ObjectIdentifier(self)
        if let registeredSelf = dirtySourceRoots[selfIdentifier]?.value,
           registeredSelf === self,
           self.sourceRangeDirty {
            return
        }

        if let parent = node.parentNode,
           let registeredParent = dirtySourceRoots[ObjectIdentifier(parent)]?.value,
           registeredParent === parent,
           registeredParent.sourceRangeDirty {
            return
        }

        if dirtySourceRoots.count >= dirtySourceRootsCleanupThreshold {
            cleanupDirtySourceRoots()
            dirtySourceRootsCleanupThreshold = max(64, dirtySourceRoots.count * 2)
        }
        dirtySourceRoots[identifier] = Weak(node)
    }

    @usableFromInline
    internal func currentDirtySourceRoots() -> [Node] {
        cleanupDirtySourceRoots()
        let selfIdentifier = ObjectIdentifier(self)
        if let registeredSelf = dirtySourceRoots[selfIdentifier]?.value,
           registeredSelf === self {
            dirtySourceRoots = [selfIdentifier: Weak(self)]
            dirtySourceRootsCleanupThreshold = 64
            return [self]
        }
        if dirtySourceRoots.count <= 1 {
            return dirtySourceRoots.values.compactMap(\.value)
        }
        var hasRegisteredAncestor: [ObjectIdentifier: Bool] = [:]
        hasRegisteredAncestor.reserveCapacity(dirtySourceRoots.count)
        var pruned: [ObjectIdentifier: Weak<Node>] = [:]
        pruned.reserveCapacity(dirtySourceRoots.count)
        var result: [Node] = []
        result.reserveCapacity(dirtySourceRoots.count)
        var path: [ObjectIdentifier] = []
        for (id, weakNode) in dirtySourceRoots {
            guard let node = weakNode.value else { continue }
            path.removeAll(keepingCapacity: true)
            var covered = false
            var current = node.parentNode
            while let ancestor = current {
                let ancestorId = ObjectIdentifier(ancestor)
                if dirtySourceRoots[ancestorId] != nil {
                    covered = true
                    break
                }
                if let cached = hasRegisteredAncestor[ancestorId] {
                    covered = cached
                    break
                }
                path.append(ancestorId)
                current = ancestor.parentNode
            }
            for visitedId in path {
                hasRegisteredAncestor[visitedId] = covered
            }
            if !covered {
                pruned[id] = weakNode
                result.append(node)
            }
        }
        dirtySourceRoots = pruned
        dirtySourceRootsCleanupThreshold = max(64, pruned.count * 2)
        return result
    }

    @usableFromInline
    internal func cleanupDirtySourceRoots() {
        dirtySourceRoots = dirtySourceRoots.filter { _, weakNode in
            weakNode.value?.sourceRangeDirty == true
        }
    }

    @usableFromInline
    internal func patchedOuterHtmlUTF8() throws -> [UInt8]? {
        guard _outputSettings.canReuseSource(parsedAsXml: parsedAsXml),
              let source = sourceBuffer?.bytes else {
            return nil
        }

        // Synthetic fragment containers have no replaceable source range. Their
        // child edits cannot be represented by splicing ranges from the input.
        guard currentDirtySourceRoots().allSatisfy({
            $0.sourceRangeIsComplete && $0.sourceRange != nil
        }) else { return nil }
        let patches = try sourcePatches()
        if patches.isEmpty, sourceRangeDirty { return nil }
        if patches.isEmpty {
            return source
        }

        var previousEnd = 0
        var totalCount = source.count
        for patch in patches {
            let range = patch.range
            guard range.isValid,
                  range.start >= previousEnd,
                  range.end <= source.count else {
                return nil
            }
            totalCount += patch.replacement.count - (range.end - range.start)
            previousEnd = range.end
        }

        var result: [UInt8] = []
        result.reserveCapacity(max(totalCount, 0))

        var cursor = 0
        for patch in patches {
            let range = patch.range
            if cursor < range.start {
                result.append(contentsOf: source[cursor..<range.start])
            }
            result.append(contentsOf: patch.replacement)
            cursor = range.end
        }
        if cursor < source.count {
            result.append(contentsOf: source[cursor..<source.count])
        }
        return result
    }

    @inline(__always)
    public func quirksMode()->Document.QuirksMode {
        return _quirksMode
    }

    @discardableResult
    @inline(__always)
    public func quirksMode(_ quirksMode: Document.QuirksMode) -> Document {
        self._quirksMode = quirksMode
        return self
    }

    @inline(__always)
	public override func copy(with zone: NSZone? = nil) -> Any {
		let clone = Document(_location)
		return copy(clone: clone)
	}

    @inline(__always)
    public override func copy(parent: Node?) -> Node {
		let clone = Document(_location)
		return copy(clone: clone, parent: parent)
	}

    public override func copy(clone: Node) -> Node {
        copyDocumentState(to: clone as! Document)
        return super.copy(clone: clone)
    }

    override func copyForDeepClone(parent: Node?) -> Node {
        let clone = Document(_location)
        copyDocumentState(to: clone)
        return copy(clone: clone, parent: parent, copyChildren: false, rebuildIndexes: false)
    }

    @inline(__always)
    public override func copy(clone: Node, parent: Node?) -> Node {
        let clone = clone as! Document
        copyDocumentState(to: clone)
        return super.copy(clone: clone, parent: parent)
    }

    private func copyDocumentState(to clone: Document) {
        clone._outputSettings = _outputSettings.copy() as! OutputSettings
        clone._quirksMode = _quirksMode
        clone.updateMetaCharset = updateMetaCharset
        clone.sourceBuffer = nil
        clone.parsedAsXml = parsedAsXml
        clone.needsHTMLBaseRefresh = needsHTMLBaseRefresh
        clone.fragmentParseSettings = fragmentParseSettings
        clone.dirtySourceRoots.removeAll(keepingCapacity: false)
        clone.dirtySourceRootsCleanupThreshold = 64
    }

}

public class OutputSettings: NSCopying {
    /**
     * The output serialization syntax.
     */
    public enum Syntax {case html, xml}

    @usableFromInline
    internal var _escapeMode: Entities.EscapeMode?
    @usableFromInline
    internal var _encoder: String.Encoding = String.Encoding.utf8 // Charset.forName("UTF-8")
    private var _prettyPrint: Bool = true
    private var _outline: Bool = false
    private var _indentAmount: UInt  = 1
    private var _maxPaddingWidth: Int = 30
    private var _syntax = Syntax.html

    public init() {}

    internal var escapesLtInAttributes: Bool { _syntax == .xml || escapeMode() == .xhtml }

    /// Source slices preserve their original entity spelling. Only the default
    /// encoding/escape policy can reuse them without bypassing output settings.
    @usableFromInline
    internal func canReuseSource(parsedAsXml: Bool) -> Bool {
        !_prettyPrint && _encoder == .utf8 && (_escapeMode == nil || (!parsedAsXml && _escapeMode == .base))
            && parsedAsXml == (_syntax == .xml)
    }

    /**
     Get the document's escape mode. HTML defaults to the base set of named
     entities. XML defaults to the XHTML set so generated markup does not
     require an HTML entity DTD. An explicit escape mode takes precedence.
     - returns: the document's current escape mode
     */
    @inline(__always)
    public func escapeMode() -> Entities.EscapeMode {
        return _escapeMode ?? (_syntax == .xml ? .xhtml : .base)
    }

    /**
     Set the document's escape mode, which determines how characters are escaped when the output character set
     does not support a given character:- using either a named or a numbered escape.
     - parameter escapeMode: the new escape mode to use
     - returns: the document's output settings, for chaining
     */
    @discardableResult
    @inline(__always)
    public func escapeMode(_ escapeMode: Entities.EscapeMode) -> OutputSettings {
        self._escapeMode = escapeMode
        return self
    }

    /**
     Get the document's current output charset, which is used to control which characters are escaped when
     generating HTML (via the `)` methods), and which are kept intact.
     
     Where possible (when parsing from a URL or File), the document's output charset is automatically set to the
     input charset. Otherwise, it defaults to UTF-8.
     
     - returns: the document's current charset.
     */
    @inline(__always)
    public func encoder() -> String.Encoding {
        return _encoder
    }
    
    @inline(__always)
    public func charset() -> String.Encoding {
        return _encoder
    }

    /**
     Update the document's output charset.
     - parameter encoder: the new charset to use.
     - returns: the document's output settings, for chaining
     */
    @discardableResult
    @inline(__always)
    public func encoder(_ encoder: String.Encoding) -> OutputSettings {
        self._encoder = encoder
        return self
    }

    @discardableResult
    @inline(__always)
    public func charset(_ e: String.Encoding) -> OutputSettings {
        return encoder(e)
    }

    /**
     Get the document's current output syntax.
     - returns: current syntax
     */
    @inline(__always)
    public func syntax() -> Syntax {
        return _syntax
    }

    /**
     Set the document's output syntax. Either `html`, with empty tags and boolean attributes (etc), or
     `xml`, with self-closing tags.
     
     - parameter syntax: serialization syntax
     - returns: the document's output settings, for chaining
     */
    @discardableResult
    @inline(__always)
    public func syntax(syntax: Syntax) -> OutputSettings {
        _syntax = syntax
        return self
    }

    /**
     Get if pretty printing is enabled. Default is true. If disabled, the HTML output methods will not re-format
     the output, and the output will generally look like the input.
     - returns: if pretty printing is enabled.
     */
    @inline(__always)
    public func prettyPrint() -> Bool {
        return _prettyPrint
    }

    /**
     Enable or disable pretty printing.
     - parameter pretty: new pretty print setting
     - returns: this, for chaining
     */
    @discardableResult
    @inline(__always)
    public func prettyPrint(pretty: Bool) -> OutputSettings {
        _prettyPrint = pretty
        return self
    }

    /**
     Get if outline mode is enabled. Default is false. If enabled, the HTML output methods will consider
     all tags as block.
     - returns: if outline mode is enabled.
     */
    @inline(__always)
    public func outline() -> Bool {
        return _outline
    }

    /**
     Enable or disable HTML outline mode.
     - parameter outlineMode: new outline setting
     - returns: this, for chaining
     */
    @discardableResult
    @inline(__always)
    public func outline(outlineMode: Bool) -> OutputSettings {
        _outline = outlineMode
        return self
    }

    /**
     Get the current tag indent amount, used when pretty printing.
     - returns: the current indent amount
     */
    @inline(__always)
    public func indentAmount() -> UInt {
        return _indentAmount
    }

    /**
     Set the indent amount for pretty printing
     - parameter indentAmount: number of spaces to use for indenting each level. Must be >= 0.
     - returns: this, for chaining
     */
    @discardableResult
    @inline(__always)
    public func indentAmount(indentAmount: UInt) -> OutputSettings {
        _indentAmount = indentAmount
        return self
    }

    /**
     Get the current max padding width, used when pretty printing.
     - returns: the current max padding width; `-1` means unlimited.
     */
    @inline(__always)
    public func maxPaddingWidth() -> Int {
        return _maxPaddingWidth
    }

    /**
     Set the max padding width for pretty printing to prevent quadratic space amplification on deeply nested trees.
     - parameter maxPaddingWidth: maximum number of indent spaces per line (default `30`, `-1` for unlimited).
     - returns: this, for chaining
     */
    @discardableResult
    @inline(__always)
    public func maxPaddingWidth(maxPaddingWidth: Int) -> OutputSettings {
        _maxPaddingWidth = maxPaddingWidth < 0 ? -1 : maxPaddingWidth
        return self
    }

    @inline(__always)
    public func copy(with zone: NSZone? = nil) -> Any {
        let clone: OutputSettings = OutputSettings()
        clone.charset(_encoder) // new charset and charset encoder
        clone._escapeMode = _escapeMode
        clone._prettyPrint = _prettyPrint
        clone._outline = _outline
        clone._indentAmount = _indentAmount
        clone._maxPaddingWidth = _maxPaddingWidth
        clone._syntax = _syntax
        // indentAmount, prettyPrint are primitives so object.clone() will handle
        return clone
    }

}
