//
//  TreeBuilder.swift
//  SwiftSoup
//
//  Created by Nabil Chatbi on 24/10/16.
//

import Foundation

public class TreeBuilder {
    static let maximumOpenElementCount = 512
    internal var maxElementCount: Int? = nil
    private var createdElementCount: Int = 0
    public var reader: CharacterReader
    var tokeniser: Tokeniser
    public var doc: Document // current doc we are building into
    public var stack: Array<Element> // the stack of open elements
    public var baseUri: [UInt8] // current base uri, for creating new elements
    public var currentToken: Token? // currentToken is used only for error tracking.
    public var errors: ParseErrorList // null when not tracking errors
    public var settings: ParseSettings
    public var tracksSourceRanges: Bool = false
    public var tracksErrors: Bool = false
    @usableFromInline
    var pendingAttributeElements: [Element] = []
    
    private let start: Token.StartTag = Token.StartTag() // start tag to process
    private let end: Token.EndTag  = Token.EndTag()
    
    /// Bulk-build suppression flag
    @usableFromInline
    var isBulkBuilding: Bool = false
    
    
    public func defaultSettings() -> ParseSettings {preconditionFailure("This method must be overridden")}
    
    public init() {
        doc =  Document([])
        reader = CharacterReader([])
        stack = Array<Element>()
        baseUri = []
        errors = ParseErrorList(0, 0)
        settings = ParseSettings(false, false)
        tokeniser = Tokeniser(reader, nil, settings)
    }
    
    @inline(__always)
    func beginBulkAppend() {
        isBulkBuilding = true
        doc.isBulkBuilding = true
    }
    
    @inline(__always)
    func endBulkAppend() {
        isBulkBuilding = false
        doc.isBulkBuilding = false
    }
    
    public func initialiseParse(_ input: [UInt8], _ baseUri: [UInt8], _ errors: ParseErrorList, _ settings: ParseSettings) {
        let trimmedBaseUri = baseUri.isEmpty ? baseUri : baseUri.trim()
        doc = Document(trimmedBaseUri)
        doc.isBulkBuilding = isBulkBuilding
        doc.fragmentParseSettings = settings
        tracksSourceRanges = settings.tracksSourceRanges()
        if tracksSourceRanges {
            doc.sourceBuffer = SourceBuffer(input, parsedAsXml: self is XmlTreeBuilder)
        } else {
            doc.sourceBuffer = nil
        }
        doc.parsedAsXml = false
        self.settings = settings
        let parseBuffer: [UInt8]
        if tracksSourceRanges, let sourceBuffer = doc.sourceBuffer {
            parseBuffer = sourceBuffer.bytes
        } else {
            parseBuffer = input
        }
        reader = CharacterReader(parseBuffer)
        self.errors = errors
        tracksErrors = errors.getMaxSize() > 0
        tokeniser = Tokeniser(reader, tracksErrors ? errors : nil, settings,
                              isXmlParser: self is XmlTreeBuilder,
                              normalizesHtmlNumericReferences: !(self is XmlTreeBuilder))
        stack = Array<Element>()
        self.baseUri = trimmedBaseUri
        pendingAttributeElements.removeAll(keepingCapacity: true)
        createdElementCount = 0
    }

    public func initialiseParse(_ input: UnsafeBufferPointer<UInt8>, owner: AnyObject?, _ baseUri: [UInt8], _ errors: ParseErrorList, _ settings: ParseSettings) {
        let trimmedBaseUri = baseUri.isEmpty ? baseUri : baseUri.trim()
        doc = Document(trimmedBaseUri)
        doc.isBulkBuilding = isBulkBuilding
        doc.fragmentParseSettings = settings
        tracksSourceRanges = settings.tracksSourceRanges()
        if tracksSourceRanges {
            let copied = Array(input)
            doc.sourceBuffer = SourceBuffer(copied, parsedAsXml: self is XmlTreeBuilder)
            reader = CharacterReader(copied)
        } else {
            doc.sourceBuffer = nil
            reader = CharacterReader(input, owner: owner)
        }
        doc.parsedAsXml = false
        self.settings = settings
        self.errors = errors
        tracksErrors = errors.getMaxSize() > 0
        tokeniser = Tokeniser(reader, tracksErrors ? errors : nil, settings,
                              isXmlParser: self is XmlTreeBuilder,
                              normalizesHtmlNumericReferences: !(self is XmlTreeBuilder))
        stack = Array<Element>()
        self.baseUri = trimmedBaseUri
        pendingAttributeElements.removeAll(keepingCapacity: true)
        createdElementCount = 0
    }
    
    func parse(_ input: [UInt8], _ baseUri: [UInt8],
               _ errors: ParseErrorList,
               _ settings: ParseSettings) throws -> Document {
        // Suppress per-append index invalidation; rebuild once at end
        beginBulkAppend()
        defer {
            endBulkAppend()
            pendingAttributeElements.removeAll(keepingCapacity: true)
        }
        
        initialiseParse(input, baseUri, errors, settings)
        // Skip the stream signature without shifting offsets in the original source.
        reader.matchConsume([0xEF, 0xBB, 0xBF])
        try runParser()
        if !tracksSourceRanges, !pendingAttributeElements.isEmpty {
            for element in pendingAttributeElements {
                element.attributes?.ensureMaterialized()
            }
        }
        return doc
    }

    func parse(_ input: UnsafeBufferPointer<UInt8>, owner: AnyObject?, _ baseUri: [UInt8],
               _ errors: ParseErrorList,
               _ settings: ParseSettings) throws -> Document {
        beginBulkAppend()
        defer {
            endBulkAppend()
            pendingAttributeElements.removeAll(keepingCapacity: true)
        }

        initialiseParse(input, owner: owner, baseUri, errors, settings)
        // Skip the stream signature without shifting offsets in the original source.
        reader.matchConsume([0xEF, 0xBB, 0xBF])
        try runParser()
        if !tracksSourceRanges, !pendingAttributeElements.isEmpty {
            for element in pendingAttributeElements {
                element.attributes?.ensureMaterialized()
            }
        }
        return doc
    }
    
    @inline(__always)
    func registerPendingAttributes(_ element: Element) {
        guard !tracksSourceRanges else { return }
        if let attributes = element.attributes,
           attributes.pendingAttributesCount > 0 {
            pendingAttributeElements.append(element)
        }
    }
    
    func prepareTokeniserForRead() {}

    public func runParser() throws {
        while (true) {
            prepareTokeniserForRead()
            let token: Token = try tokeniser.read()
            try process(token)
            if (token.type == Token.TokenType.EOF) {
                break
            }
        }
    }

    @discardableResult
    @inline(__always)
    public func process(_ token: Token)throws->Bool {preconditionFailure("This method must be overridden")}
    
    @discardableResult
    @inline(__always)
    public func processStartTag(_ name: [UInt8]) throws -> Bool {
        if (currentToken === start) { // don't recycle an in-use token
            return try process(Token.StartTag().name(name))
        }
        return try process(start.reset().name(name))
    }
    
    @discardableResult
    @inline(__always)
    public func processStartTag(_ name: String) throws -> Bool {
        return try processStartTag(name.utf8Array)
    }
    
    @discardableResult
    @inline(__always)
    public func processStartTag(_ name: [UInt8], _ attrs: Attributes) throws -> Bool {
        if (currentToken === start) { // don't recycle an in-use token
            return try process(Token.StartTag().nameAttr(name, attrs))
        }
        start.reset()
        start.nameAttr(name, attrs)
        return try process(start)
    }
    
    @discardableResult
    @inline(__always)
    public func processStartTag(_ name: String, _ attrs: Attributes) throws -> Bool {
        return try processStartTag(name.utf8Array, attrs)
    }
    
    @discardableResult
    @inline(__always)
    public func processEndTag(_ name: [UInt8]) throws -> Bool {
        if (currentToken === end) { // don't recycle an in-use token
            return try process(Token.EndTag().name(name))
        }
        
        return try process(end.reset().name(name))
    }

    
    @discardableResult
    @inline(__always)
    public func processEndTag(_ name: String) throws -> Bool {
        return try processEndTag(name.utf8Array)
    }
    
    @inline(__always)
    public func currentElement() -> Element? {
        return stack.last
    }

    func parsedOpenElementCount() -> Int {
        stack.count
    }

    func ensureCanOpenElement() throws {
        guard parsedOpenElementCount() < Self.maximumOpenElementCount else {
            throw Exception.Error(
                type: .IllegalArgumentException,
                Message: "HTML/XML parser cannot open more than \(Self.maximumOpenElementCount) elements"
            )
        }
    }

    @inline(__always)
    func ensureCanCreateElement() throws {
        guard let maxElementCount else { return }
        guard createdElementCount < maxElementCount else {
            throw Exception.Error(
                type: .IllegalArgumentException,
                Message: "HTML/XML parser cannot create more than \(maxElementCount) elements"
            )
        }
        createdElementCount &+= 1
    }
}
