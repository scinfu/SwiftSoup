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
    private func insertNode(_ node: Node)throws {
        if stack.isEmpty {
            try doc.appendChild(node)
        } else {
            try currentElement()?.appendChild(node)
        }
        node.treeBuilder = self
        if node.sourceBuffer == nil {
            node.sourceBuffer = doc.sourceBuffer
        }
    }
    
    @discardableResult
    func insert(_ startTag: Token.StartTag) throws -> Element {
        startTag.ensureAttributes()
        // For unknown tags, remember this is self closing for output
        let tag: Tag = try startTag.resolveTag(settings, isSelfClosing: startTag.isSelfClosing())
        // todo: wonder if for xml parsing, should treat all tags as unknown? because it's not html.
        let skipChildReserve = startTag.isSelfClosing() || isBulkBuilding
        if !startTag.isSelfClosing() {
            try ensureCanOpenElement()
        }
        let el: Element
        if let attributes = startTag._attributes {
            el = try Element(tag, baseUri, settings.normalizeAttributes(attributes), skipChildReserve: skipChildReserve)
        } else {
            el = Element(tag, baseUri, skipChildReserve: skipChildReserve)
        }
        el.treeBuilder = self
        if let range = startTag.sourceRange {
            if startTag.isSelfClosing() {
                el.setSourceRange(range, complete: true)
            } else {
                el.setSourceRange(range, complete: false)
            }
        }
        try insertNode(el)
        if (startTag.isSelfClosing()) {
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
        }
    }
    
    func parseFragment(_ inputFragment: [UInt8], _ baseUri: [UInt8], _ errors: ParseErrorList, _ settings: ParseSettings) throws -> Array<Node> {
        beginBulkAppend()
        defer { endBulkAppend() }
        initialiseParse(inputFragment, baseUri, errors, settings)
        try runParser()
        return doc.getChildNodes()
    }
}
