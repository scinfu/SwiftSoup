//
//  XmlTreeBuilder.swift
//  SwiftSoup
//
//  Created by Nabil Chatbi on 14/10/16.
//

import Foundation

/**
 Use the `XmlTreeBuilder` when you want to parse XML without any of the HTML DOM rules being applied to the
 document.
 
 Usage example:
 ```swift
 let xmlDoc = SwiftSoup.parse(html, baseUrl, Parser.xmlParser())
 ```
 */
public class XmlTreeBuilder: TreeBuilder {
    private var isParsingDeclaration = false
    private var openTagIndices: [[UInt8]: [Int]] = [:]
    private var openTagStackCount: Int = 0
    private static let xhtmlNamespaceBytes: [UInt8] = Array("http://www.w3.org/1999/xhtml".utf8)
    private static let svgNamespaceBytes: [UInt8] = Array("http://www.w3.org/2000/svg".utf8)
    private static let mathmlNamespaceBytes: [UInt8] = Array("http://www.w3.org/1998/Math/MathML".utf8)

    private var defaultNamespaceStack: [(depth: Int, namespace: Element.Namespace)] = []
    private var currentDefaultNamespace: Element.Namespace = .other
    private var prefixNamespaceStacks: [[UInt8]: [(depth: Int, namespace: Element.Namespace)]] = [:]
    private var prefixNamespaceUndoStack: [(depth: Int, prefix: [UInt8])] = []
    
    public override init() {
        super.init()
    }
    
    public override func defaultSettings() -> ParseSettings {
        return ParseSettings.preserveCase
    }
    
    public func parse(_ input: [UInt8], _ baseUri: [UInt8]) throws -> Document {
        return try parse(input, baseUri, ParseErrorList.noTracking(), ParseSettings.preserveCase)
    }
    
    public func parse(_ input: String, _ baseUri: String) throws -> Document {
        return try parse(input.utf8Array, baseUri.utf8Array, ParseErrorList.noTracking(), ParseSettings.preserveCase)
    }
    
    override public func initialiseParse(_ input: [UInt8], _ baseUri: [UInt8], _ errors: ParseErrorList, _ settings: ParseSettings) {
        super.initialiseParse(input, baseUri, errors, settings)
        initialiseXmlDocument()
    }

    override public func initialiseParse(_ input: UnsafeBufferPointer<UInt8>, owner: AnyObject?, _ baseUri: [UInt8], _ errors: ParseErrorList, _ settings: ParseSettings) {
        super.initialiseParse(input, owner: owner, baseUri, errors, settings)
        initialiseXmlDocument()
    }

    private func initialiseXmlDocument() {
        openTagIndices.removeAll(keepingCapacity: true)
        defaultNamespaceStack.removeAll(keepingCapacity: true)
        currentDefaultNamespace = .other
        if !prefixNamespaceStacks.isEmpty {
            prefixNamespaceStacks.removeAll(keepingCapacity: true)
        }
        if !prefixNamespaceUndoStack.isEmpty {
            prefixNamespaceUndoStack.removeAll(keepingCapacity: true)
        }
        stack.append(doc) // place the document onto the stack. differs from HtmlTreeBuilder (not on stack)
        openTagIndices[doc.nodeNameUTF8(), default: []].append(0)
        openTagStackCount = stack.count
        doc.outputSettings().syntax(syntax: OutputSettings.Syntax.xml)
        doc.parsedAsXml = true
    }

    override func parsedOpenElementCount() -> Int {
        stack.count - (stack.first === doc ? 1 : 0)
    }
    
    override public func process(_ token: Token) throws -> Bool {
        // start tag, end tag, doctype, comment, character, eof
        switch (token.type) {
        case .StartTag:
            try insert(token.asStartTag())
            break
        case .EndTag:
            try popStackToClose(token.asEndTag())
            break
        case .Comment:
            try insert(token.asComment())
            break
        case .Char:
            try insert(token.asCharacter())
            break
        case .Doctype:
            try insert(token.asDoctype())
            break
        case .EOF: // could put some normalisation here if desired
            break
            //        default:
            //            try Validate.fail(msg: "Unexpected token type: " + token.tokenType())
        }
        return true
    }
    
    @inline(__always)
    private static func parseNamespace(_ value: [UInt8]) -> Element.Namespace {
        if value == xhtmlNamespaceBytes { return .html }
        if value == svgNamespaceBytes { return .svg }
        if value == mathmlNamespaceBytes { return .mathml }
        return .other
    }

    @inline(__always)
    private static func isASCIIWhitespace(_ byte: UInt8) -> Bool {
        byte == 32 || (byte >= 9 && byte <= 13)
    }

    @inline(__always)
    private static func hasXmlnsKeyPrefix(_ bytes: UnsafeBufferPointer<UInt8>) -> Bool {
        var start = 0
        var end = bytes.count
        while start < end && isASCIIWhitespace(bytes[start]) { start += 1 }
        while end > start && isASCIIWhitespace(bytes[end - 1]) { end -= 1 }
        let len = end - start
        // Attribute names have already been normalized according to the parser
        // settings. In case-preserving XML, XMLNS is an ordinary attribute.
        guard len >= 5, bytes[start..<end].starts(with: "xmlns".utf8) else { return false }
        return len == 5 || (len > 6 && bytes[start + 5] == 58) // ':' and a nonempty prefix
    }

    @inline(__always)
    private static func attributesMayContainXmlns(_ attrs: Attributes) -> Bool {
        if let pending = attrs.pendingAttributes {
            for idx in 0..<attrs.pendingAttributesCount {
                let item = pending[idx]
                if let nameBytes = item.nameBytes {
                    if nameBytes.withUnsafeBufferPointer(hasXmlnsKeyPrefix) { return true }
                } else if let nameSlice = item.nameSlice {
                    if nameSlice.withUnsafeBytes(hasXmlnsKeyPrefix) { return true }
                }
            }
        }
        for attr in attrs.attributes {
            if attr.getKeyUTF8().withUnsafeBufferPointer(hasXmlnsKeyPrefix) {
                return true
            }
        }
        return false
    }

    @inline(__always)
    private func namespacePrefix(_ bytes: ArraySlice<UInt8>) -> [UInt8] {
        // Only fold when one side of the binding has already lost its case.
        if settings.preservesTagCase() && settings.preservesAttributeCase() {
            return Array(bytes)
        }
        var out: [UInt8] = []
        out.reserveCapacity(bytes.count)
        for b in bytes {
            out.append((b >= 65 && b <= 90) ? (b | 0x20) : b)
        }
        return out
    }

    private func pushXmlnsDeclarations(from attrs: Attributes, depth: Int) -> Bool {
        guard Self.attributesMayContainXmlns(attrs) else { return false }
        attrs.ensureMaterialized()
        var pushedAny = false
        var sawDefault = false
        var sawPrefixes: Set<[UInt8]>? = nil
        for attr in attrs.attributes {
            let key = attr.getKeyUTF8()
            guard key.withUnsafeBufferPointer(Self.hasXmlnsKeyPrefix) else { continue }
            var start = 0
            var end = key.count
            while start < end && Self.isASCIIWhitespace(key[start]) { start += 1 }
            while end > start && Self.isASCIIWhitespace(key[end - 1]) { end -= 1 }
            let len = end - start
            if len == 5 {
                guard !sawDefault else { continue }
                sawDefault = true
                let ns = Self.parseNamespace(attr.getValueUTF8())
                defaultNamespaceStack.append((depth: depth, namespace: ns))
                currentDefaultNamespace = ns
                pushedAny = true
            } else {
                let prefix = namespacePrefix(key[(start + 6)..<end])
                if sawPrefixes == nil {
                    sawPrefixes = [prefix]
                } else if !sawPrefixes!.insert(prefix).inserted {
                    continue
                }
                let ns = Self.parseNamespace(attr.getValueUTF8())
                prefixNamespaceStacks[prefix, default: []].append((depth: depth, namespace: ns))
                prefixNamespaceUndoStack.append((depth: depth, prefix: prefix))
                pushedAny = true
            }
        }
        return pushedAny
    }

    @inline(__always)
    private func popNamespaces(toDepth depth: Int) {
        if let lastDefault = defaultNamespaceStack.last, lastDefault.depth >= depth {
            while let last = defaultNamespaceStack.last, last.depth >= depth {
                defaultNamespaceStack.removeLast()
            }
            currentDefaultNamespace = defaultNamespaceStack.last?.namespace ?? .other
        }
        if let lastUndo = prefixNamespaceUndoStack.last, lastUndo.depth >= depth {
            while let last = prefixNamespaceUndoStack.last, last.depth >= depth {
                prefixNamespaceUndoStack.removeLast()
                prefixNamespaceStacks[last.prefix]?.removeLast()
                if prefixNamespaceStacks[last.prefix]?.isEmpty == true {
                    prefixNamespaceStacks.removeValue(forKey: last.prefix)
                }
            }
        }
    }

    @inline(__always)
    private func resolveElementNamespace(for tagNameUTF8: [UInt8]) -> Element.Namespace {
        if let colonIndex = tagNameUTF8.firstIndex(of: 58) { // ':'
            guard !prefixNamespaceStacks.isEmpty else { return .other }
            let prefix = namespacePrefix(tagNameUTF8[..<colonIndex])
            return prefixNamespaceStacks[prefix]?.last?.namespace ?? .other
        }
        return currentDefaultNamespace
    }

    @inline(__always)
    private func insertNode(_ node: Node)throws {
        let parent: Element = stack.last ?? doc
        if isBulkBuilding, node._parentNode == nil && node._detachedParentNode == nil {
            node.setParentNodeBulk(parent)
            parent.childNodes.append(node)
            node.setSiblingIndex(parent.childNodes.count - 1)
        } else {
            try parent.appendChild(node)
        }
    }
    
    @discardableResult
    func insert(_ startTag: Token.StartTag) throws -> Element {
        startTag.ensureAttributes()
        // For unknown tags, remember this is self closing for output
        let isSelfClosing = startTag.isSelfClosing()
        let tag: Tag = try startTag.resolveTag(settings, isSelfClosing: isSelfClosing)
        // todo: wonder if for xml parsing, should treat all tags as unknown? because it's not html.
        let skipChildReserve = isSelfClosing || isBulkBuilding
        if !isSelfClosing {
            try ensureCanOpenElement()
        }
        try ensureCanCreateElement()
        let el: Element
        if let attributes = startTag._attributes {
            el = try Element(tag, baseUri, settings.normalizeAttributes(attributes), skipChildReserve: skipChildReserve)
        } else {
            el = Element(tag, baseUri, skipChildReserve: skipChildReserve)
        }
        let elementDepth = stack.count
        let pushedXmlns = el.attributes.map { pushXmlnsDeclarations(from: $0, depth: elementDepth) } ?? false
        el.elementNamespace = resolveElementNamespace(for: el.tagNameUTF8())
        el.usesXMLAttributeNames = true
        if let range = startTag.sourceRange {
            if isSelfClosing {
                el.setSourceRange(range, complete: true)
            } else {
                el.setSourceRange(range, complete: false)
            }
        }
        do {
            try insertNode(el)
        } catch {
            if pushedXmlns { popNamespaces(toDepth: elementDepth) }
            throw error
        }
        if isSelfClosing {
            if pushedXmlns { popNamespaces(toDepth: elementDepth) }
            tokeniser.acknowledgeSelfClosingFlag()
        } else {
            let index = stack.count
            stack.append(el)
            if index == openTagStackCount {
                openTagIndices[el.nodeNameUTF8(), default: []].append(index)
                openTagStackCount = stack.count
            }
        }
        return el
    }

    func insert(_ commentToken: Token.Comment)throws {
        let comment: Comment = Comment(slice: commentToken.takeDataSlice(), baseUri)
        var insert: Node = comment
        if commentToken.bogus && !isParsingDeclaration { // xml declarations are emitted as bogus comments (which is right for html, but not xml)
                                  // so we do a bit of a hack and parse the data as an element to pull the attributes out
            let data: String = comment.getData()
            if (data.count > 1 && (data.startsWith("!") || data.startsWith("?"))) {
                // Only elements from this helper parse can become declaration targets.
                // Nested bogus comments must not recursively invoke another XML parser.
                let declarationBuilder = XmlTreeBuilder()
                declarationBuilder.isParsingDeclaration = true
                // Declaration attributes must obey the same normalization and
                // retention settings as attributes on ordinary XML elements.
                let declarationParser = Parser(declarationBuilder).settings(settings)
                let stripsTrailingDelimiter = data.hasSuffix("?") || data.hasSuffix("!")
                let innerLength = data.count - (stripsTrailingDelimiter ? 2 : 1)
                if innerLength > 0 {
                    let doc: Document = try SwiftSoup.parse("<" + data.substring(1, innerLength) + ">", String(decoding: baseUri, as: UTF8.self), declarationParser)
                    // Malformed declarations may parse as text or comments only.
                    // Keep the original bogus comment when there is no target element.
                    if let el = doc.children().first() {
                        insert = XmlDeclaration(el.tagNameUTF8(), comment.getBaseUriUTF8(), data.startsWith("!"))
                        insert.getAttributes()?.addAll(incoming: el.getAttributes())
                    }
                }
            }
        }
        if let range = commentToken.sourceRange {
            insert.setSourceRange(range, complete: true)
        }
        try insertNode(insert)
    }
    
    @inline(__always)
    func insert(_ characterToken: Token.Char)throws {
        let node: Node = {
            // Source ranges describe spelling, not decoded character data.
            // Keep decoded entity values while retaining the range separately.
            if let slice = characterToken.getDataSlice() {
                return TextNode(slice: slice, baseUri: baseUri)
            }
            return TextNode(characterToken.getData()!, baseUri)
        }()
        if let range = characterToken.sourceRange {
            node.setSourceRange(range, complete: true)
        }
        try insertNode(node)
    }
    
    @inline(__always)
    func insert(_ d: Token.Doctype)throws {
        let doctypeNode = DocumentType(
            nameSlice: settings.normalizeTag(d.takeNameSlice()),
            pubSysKeySlice: d.getPubSysKeySlice(),
            publicIdSlice: d.takePublicIdentifierSlice(),
            systemIdSlice: d.takeSystemIdentifierSlice(),
            baseUri: baseUri
        )
        if let range = d.sourceRange {
            doctypeNode.setSourceRange(range, complete: true)
        }
        try insertNode(doctypeNode)
    }
    
    /**
     If the stack contains an element with this tag's name, pop up the stack to remove the first occurrence. If not
     found, skips.
     
     - parameter endTag:
     */
    @inline(__always)
    private func popStackToClose(_ endTag: Token.EndTag) throws {
        let elName = try endTag.name()

        if type(of: settings) == ParseSettings.self,
           isBulkBuilding,
           stack.count == openTagStackCount {
            guard let index = openTagIndices[elName]?.last else {
                return
            }
            if index < stack.count && stack[index].nodeNameUTF8() == elName {
                if let endRange = endTag.sourceRange {
                    stack[index].setSourceRangeEnd(endRange.end)
                }
                var i = stack.count
                while i > index {
                    i &-= 1
                    let poppedName = stack[i].nodeNameUTF8()
                    _ = openTagIndices[poppedName]?.popLast()
                }
                stack.removeSubrange(index..<stack.count)
                openTagStackCount = stack.count
                popNamespaces(toDepth: index)
                return
            }
            // Stack was externally mutated while keeping the same count; fall back.
            openTagStackCount = -1
        }

        // Fallback if external code mutated the public stack directly.
        let targetIndex = stack.lastIndex {
            $0.nodeNameUTF8() == elName
        }

        if let index = targetIndex {
            if let endRange = endTag.sourceRange {
                stack[index].setSourceRangeEnd(endRange.end)
            }
            stack.removeSubrange(index..<stack.count)
            popNamespaces(toDepth: index)
        }
    }
    
    func parseFragment(_ inputFragment: [UInt8], _ baseUri: [UInt8], _ errors: ParseErrorList,
                       _ settings: ParseSettings, context: Element? = nil) throws -> Array<Node> {
        beginBulkAppend()
        defer { endBulkAppend() }
        initialiseParse(inputFragment, baseUri, errors, settings)
        if let context {
            // Replay live declarations from outermost to innermost. Depth zero
            // is below every fragment element, so closing a top-level element
            // restores the insertion context for the next sibling.
            var declarations: [Attributes] = []
            var current: Element? = context
            while let element = current, !(element is Document) {
                if let attributes = element.attributes { declarations.append(attributes) }
                current = element.parentNode as? Element
            }
            for attributes in declarations.reversed() {
                _ = pushXmlnsDeclarations(from: attributes, depth: 0)
            }
        }
        try runParser()
        return doc.getChildNodes()
    }
}
