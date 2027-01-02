//
//  HtmlTreeBuilder.swift
//  SwiftSoup
//
//  Created by Nabil Chatbi on 24/10/16.
//

import Foundation

/**
 * HTML Tree Builder; creates a DOM from Tokens.
 */
class HtmlTreeBuilder: TreeBuilder {
    enum PendingTableCharacter {
        case slice(ByteSlice)
        case bytes([UInt8])
    }

    
    private enum TagSets {
        // tag searches
        static let inScope = ParsingStrings(["applet", "caption", "html", "table", "td", "th", "marquee", "object", "template"])
        static let list = ParsingStrings(["ol", "ul"])
        static let button = ParsingStrings(["button"])
        static let tableScope = ParsingStrings(["html", "table", "template"])
        static let selectScope = ParsingStrings(["optgroup", "option"])
        static let endTags = ParsingStrings(["dd", "dt", "li", "option", "optgroup", "p", "rb", "rp", "rt", "rtc"])
        static let titleTextarea = ParsingStrings(["title", "textarea"])
        static let frames = ParsingStrings(["iframe", "noembed", "noframes", "style", "xmp"])
        static let liBreakers = ParsingStrings(["address", "div", "p"])
        static let templateUTF8: [UInt8] = "template".utf8Array
        
        static let special = ParsingStrings(["address", "applet", "area", "article", "aside", "base", "basefont", "bgsound",
                                             "blockquote", "body", "br", "button", "caption", "center", "col", "colgroup", "command", "dd",
                                             "details", "dir", "div", "dl", "dt", "embed", "fieldset", "figcaption", "figure", "footer", "form",
                                             "frame", "frameset", "h1", "h2", "h3", "h4", "h5", "h6", "head", "header", "hgroup", "hr", "html",
                                             "iframe", "img", "input", "isindex", "li", "link", "listing", "main", "marquee", "menu", "meta", "nav",
                                             "noembed", "noframes", "noscript", "object", "ol", "p", "param", "plaintext", "pre", "script",
                                             "search", "section", "select", "style", "summary", "table", "tbody", "td", "textarea", "tfoot", "th", "thead",
                                             "title", "tr", "ul", "wbr", "xmp", "template"])
    }
    
    private enum StackContexts {
        static let table = ParsingStrings(["table"])
        static let tableBody = ParsingStrings(["tbody", "tfoot", "thead"])
        static let tableRow = ParsingStrings(["tr"])
        static let fosterTargets = ParsingStrings(["table", "tbody", "tfoot", "thead", "tr"])
    }
    
    var templateModes: [HtmlTreeBuilderState] = []
    private var _state: HtmlTreeBuilderState = HtmlTreeBuilderState.Initial // the current state
    private var _originalState: HtmlTreeBuilderState = HtmlTreeBuilderState.Initial // original / marked state
    
    // Saved on the first active <base href>, even if its URL is unusable.
    private var fallbackBaseUri: [UInt8]?
    private var headElement: Element? // the current head element
    private var formElement: FormElement? // the current form element
    private var fragmentContextForm: FormElement? // parsing context only, never mutated by the fragment parser
    private var contextElement: Element? // fragment parse context -- could be null even if fragment parsing
    private var formattingElements: Array<Element?> = Array<Element?>() // active (open) formatting elements
    private var pendingTableCharacters: Array<PendingTableCharacter> =  Array<PendingTableCharacter>() // chars in table to be shifted out
    private var emptyEnd: Token.EndTag = Token.EndTag() // reused empty end tag
    
    private var _framesetOk: Bool = true // if ok to go into frameset
    private var fosterInserts: Bool = false // if next inserts should be fostered
    private var fragmentParsing: Bool = false // if parsing a fragment of html
    private var hasCompletedOpenElement: Bool = false // if an element still on the stack already completed its source range
    var ignoreNextLineFeed: Bool = false
    // Only true inside the private fragment parse loop, not manual token processing.
    private var constructingFragment: Bool = false
    // Custom settings can run caller code while resolving tags/attributes.
    // Preserve a conservative decision for the whole parse, even if a callback
    // replaces `settings` with a built-in instance before its next scope check.
    private var allowsIncrementalScopeTracking: Bool = true

    private var stackTrackingDirty: Bool = true
    private var stackForeignElementCount: Int = 0
    private var stackElementIds: Set<ObjectIdentifier> = []
    private var stackTagIdP: [Int] = []
    private var stackInScopeBoundary: [Int] = []
    private var stackListScopeBoundary: [Int] = []
    private var stackTagIdButtonScopeBoundary: [Int] = []
    private var stackTableScopeBoundary: [Int] = []
    private var stackSpecialIndices: [Int] = []
    private var stackNonLiBreakerSpecialIndices: [Int] = []
    private var stackModeRelevantIndices: [Int] = []
    private var stackTagIdPositions: [Token.Tag.TagId: [Int]] = [:]
    private var stackCustomNamePositions: [[UInt8]: [Int]] = [:]
    private var formattingScopeTagNames: Set<[UInt8]> = []
    private var formattingScopeTagNamesDirty: Bool = false

    
    public override init() {
        super.init()
    }
    
    public override func defaultSettings() -> ParseSettings {
        return ParseSettings.htmlDefault
    }

    
    private func resetParseState() {
        templateModes.removeAll(keepingCapacity: true)
        _state = .Initial
        _originalState = .Initial
        fallbackBaseUri = nil
        headElement = nil
        formElement = nil
        contextElement = nil
        formattingElements.removeAll(keepingCapacity: true)
        formattingScopeTagNames.removeAll(keepingCapacity: true)
        formattingScopeTagNamesDirty = false
        pendingTableCharacters.removeAll(keepingCapacity: true)
        emptyEnd.reset()
        _framesetOk = true
        fosterInserts = false
        fragmentParsing = false
        hasCompletedOpenElement = false
        ignoreNextLineFeed = false
        constructingFragment = false
        currentToken = nil
    }

    override func initialiseParse(_ input: [UInt8], _ baseUri: [UInt8], _ errors: ParseErrorList, _ settings: ParseSettings) {
        resetParseState()
        super.initialiseParse(input, baseUri, errors, settings)
        allowsIncrementalScopeTracking = type(of: settings) == ParseSettings.self && !settings.preservesTagCase()
        resetStackTracking()
    }

    func adjustedCurrentElement() -> Element? {
        if fragmentParsing, stack.count == 1 { return contextElement }
        return currentElement()
    }

    override func prepareTokeniserForRead() {
        tokeniser.allowsCdata = (adjustedCurrentElement()?.namespace() ?? .html) != .html
    }

    override func initialiseParse(_ input: UnsafeBufferPointer<UInt8>, owner: AnyObject?, _ baseUri: [UInt8], _ errors: ParseErrorList, _ settings: ParseSettings) {
        resetParseState()
        super.initialiseParse(input, owner: owner, baseUri, errors, settings)
        allowsIncrementalScopeTracking = type(of: settings) == ParseSettings.self
        resetStackTracking()
    }

    override func endBulkAppend() {
        super.endBulkAppend()
        stackTrackingDirty = true
    }

    func parseFragment(_ inputFragment: [UInt8], _ context: Element?, _ baseUri: [UInt8], _ errors: ParseErrorList, _ settings: ParseSettings, forMutation: Bool = false) throws -> Array<Node> {
        // context may be null
        _state = HtmlTreeBuilderState.Initial
        initialiseParse(inputFragment, baseUri, errors, settings)
        // For DOM edits the destination decides which base wins after insertion.
        doc.hasExplicitBaseUri = forMutation
        defer {
            constructingFragment = false
            stackTrackingDirty = true
            fragmentContextForm = nil
        }
        contextElement = context
        fragmentParsing = true
        var root: Element? = nil
        
        if let context = context {
            if let d = context.ownerDocument() { // quirks setup:
                doc.quirksMode(d.quirksMode())
            }
            
            // initialise the tokeniser state:
            let contextTagName = context.tagNameNormalUTF8()
            if context.namespace() != .html {
                tokeniser.transition(TokeniserState.Data)
            } else if TagSets.titleTextarea.contains(contextTagName) {
                tokeniser.transition(TokeniserState.Rcdata)
            } else if TagSets.frames.contains(contextTagName) {
                tokeniser.transition(TokeniserState.Rawtext)
            } else {
                switch contextTagName {
                case UTF8Arrays.script:
                    tokeniser.transition(TokeniserState.ScriptData)
                case UTF8Arrays.noscript:
                    tokeniser.transition(TokeniserState.Data) // if scripting enabled, rawtext
                case UTF8Arrays.plaintext:
                    tokeniser.transition(TokeniserState.PLAINTEXT)
                default:
                    tokeniser.transition(TokeniserState.Data)
                }
            }
            
            if context.tagNameNormal() == "template", context.namespace() == .html {
                templateModes.append(.InTemplate)
            }
            root = try Element(Tag.valueOf(UTF8Arrays.html, settings), baseUri)
            try Validate.notNull(obj: root)
            try ensureCanOpenElement()
            try doc.appendChild(root!)
            try push(root!)
            resetInsertionMode()
            
            // A form or template boundary prevents an outer form from
            // supplying the fragment's parsing context.
            let contextChain: Elements = context.parents()
            contextChain.add(0, context)
            for parent: Element in contextChain.array() {
                if parent.isHTMLFormOrTemplate {
                    formElement = parent as? FormElement
                    fragmentContextForm = formElement
                    break
                }
            }
        }
        
        // Context setup invokes open methods such as parents(). Callers can
        // edit the public stack there, before this private parser loop begins.
        allowsIncrementalScopeTracking = allowsIncrementalScopeTracking && type(of: self.settings) == ParseSettings.self
        constructingFragment = true
        resetStackTracking()
        try runParser()
        if (context != nil && root != nil) {
            return root!.getChildNodes()
        } else {
            return doc.getChildNodes()
        }
    }

    
    @discardableResult
    public override func process(_ token: Token)throws->Bool {
        if shouldProcessForeign(token) {
            // Keep currentToken in sync for source ranges and error reporting.
            return try process(token, .ForeignContent)
        }
        if ignoreNextLineFeed {
            ignoreNextLineFeed = false
            if token.type == .Char {
                let character = token.asCharacter()
                let isRawInputSlice = character.dataSlice != nil
                let first = character.dataSlice?.first ?? character.data?.first
                let skipsLineFeed = first == TokeniserStateVars.newLineByte
                let skipsRawCarriageReturn = isRawInputSlice && first == TokeniserStateVars.carriageReturnByte
                if skipsLineFeed || skipsRawCarriageReturn, var data = character.getData() {
                    let skippedBytes = skipsRawCarriageReturn && data.count > 1 && data[1] == TokeniserStateVars.newLineByte ? 2 : 1
                    data.removeFirst(skippedBytes)
                    guard !data.isEmpty else { return true }
                    character.data(data)
                    // The emitted text no longer maps to the complete source token.
                    character.sourceRange = nil
                }
            }
        }
        if !tracksErrors, !tracksSourceRanges, _state == .InBody {
            switch token.type {
            case .Char:
                let c = token.asCharacter()
                let data = c.getDataSlice()
                if let data, data.count == 1, data.first == TokeniserStateVars.nullByte {
                    return false
                }
                let wasFramesetOk = framesetOk()
                let isWhitespace = wasFramesetOk ? HtmlTreeBuilderState.isWhitespace(data) : false
                if lastFormattingElement() != nil {
                    try reconstructFormattingElements()
                }
                try insert(c)
                if wasFramesetOk && !isWhitespace {
                    framesetOk(false)
                }
                return true
            case .Comment:
                try insert(token.asComment())
                return true
            default:
                break
            }
        }
        if !tracksErrors && !tracksSourceRanges {
            return try self._state.process(token, self)
        }
        let trackToken = tracksErrors || (tracksSourceRanges && token.type == Token.TokenType.EndTag)
        if trackToken {
            currentToken = token
        } else if tracksSourceRanges {
            currentToken = nil
        }
        return try self._state.process(token, self)
    }
    
    @discardableResult
    func process(_ token: Token, _ state: HtmlTreeBuilderState)throws->Bool {
        if !tracksErrors && !tracksSourceRanges {
            return try state.process(token, self)
        }
        let trackToken = tracksErrors || (tracksSourceRanges && token.type == Token.TokenType.EndTag)
        if trackToken {
            currentToken = token
        } else if tracksSourceRanges {
            currentToken = nil
        }
        return try state.process(token, self)
    }
    
    func transition(_ state: HtmlTreeBuilderState) {
        self._state = state
    }

    @inline(__always)
    func markStructuralChange(_ node: Node? = nil) {
        guard let node = node ?? currentElement() else { return }
        if (isBulkBuilding || constructingFragment), doc.sourceRangeDirty,
           doc.dirtySourceRoots[ObjectIdentifier(doc)]?.value === doc {
            // Only parser-owned construction can use the known document. Public
            // TreeBuilder stack edits outside parsing must retain owner dispatch.
            // The current parser tree is already covered. A newly synthesized
            // detached element also has no document registration to perform.
            node.markSourceDirty(force: true, registerDirtyRoot: false)
        } else {
            node.markSourceDirty(force: true)
        }
    }
    
    func state() -> HtmlTreeBuilderState {
        return _state
    }
    
    func markInsertionMode() {
        _originalState = _state
    }


    
    func originalState() -> HtmlTreeBuilderState {
        return _originalState
    }
    
    func framesetOk(_ framesetOk: Bool) {
        self._framesetOk = framesetOk
    }
    
    func framesetOk() -> Bool {
        return _framesetOk
    }
    
    func getDocument() -> Document {
        return doc
    }
    
    func getBaseUri() -> [UInt8] {
        return baseUri
    }
    
    func maybeSetBaseUri(_ base: Element) {
        guard !doc.hasExplicitBaseUri, !hasTemplateMode() else { return }
        // Every base element resolves its own href against the original URL.
        // Only the first one with an href can change other nodes' base URI.
        if let fallbackBaseUri {
            base.baseUri = fallbackBaseUri
            return
        }
        fallbackBaseUri = baseUri
        baseUri = doc.resolvedHTMLBase(base)
        doc.applyHTMLBase(baseUri)
    }
    
    func isFragmentParsing() -> Bool {
        return fragmentParsing
    }
    
    func error(_ state: HtmlTreeBuilderState) {
        if (tracksErrors && errors.canAddError() && currentToken != nil) {
            errors.add(ParseError(reader.getPos(), "Unexpected token [\(currentToken!.tokenType())] when in state [\(state.rawValue)]"))
        }
    }
    
    @inlinable
    @discardableResult
    func insert(_ startTag: Token.StartTag) throws -> Element {
        // handle empty unknown tags
        // when the spec expects an empty tag, will directly hit insertEmpty, so won't generate this fake end tag.
        let isSelfClosing = startTag.isSelfClosing()
        if isSelfClosing {
            try ensureCanOpenElement()
            let el: Element = try insertEmpty(startTag)
            try push(el)
            tokeniser.transition(TokeniserState.Data) // handles <script />, otherwise needs breakout steps from script data
            try tokeniser.emit(emptyEnd.reset().name(el.tagNameUTF8()))  // ensure we get out of whatever state we are in. emitted for yielded processing
            return el
        }
        let hasAttributes = startTag.hasAnyAttributes()
        if hasAttributes {
            startTag.ensureAttributes()
        }
        // Resolve tag once and avoid normalizeAttributes when there are no attrs.
        let tag: Tag = try startTag.resolveTag(settings, isSelfClosing: isSelfClosing)
        let skipChildReserve = isBulkBuilding || !hasAttributes
        let el: Element
        if hasAttributes {
            if let attributes = startTag._attributes {
                if attributes.attributes.isEmpty && attributes.pendingAttributesCount == 0 {
                    el = Element(tag, baseUri, skipChildReserve: skipChildReserve)
                } else if startTag.attributesAreNormalized() || settings.preservesAttributeCase() || !startTag.hasUppercaseAttributeNames() {
                    el = Element(tag, baseUri, attributes, skipChildReserve: skipChildReserve)
                } else {
                    el = try Element(tag, baseUri, settings.normalizeAttributes(attributes), skipChildReserve: skipChildReserve)
                }
            } else {
                el = Element(tag, baseUri, skipChildReserve: skipChildReserve)
            }
        } else {
            el = Element(tag, baseUri, skipChildReserve: skipChildReserve)
        }
        if hasAttributes {
            registerPendingAttributes(el)
        }
        if let range = startTag.sourceRange {
            el.setSourceRange(range, complete: false)
        }
        try insert(el)
        return el
    }
    
    @discardableResult
    func insertStartTag(_ startTagName: [UInt8], attributes: Attributes? = nil) throws -> Element {
        let tag: Tag
        if settings.preservesTagCase() {
            tag = try Tag.valueOf(startTagName, settings)
        } else if let tagId = Token.Tag.tagIdForBytes(startTagName),
                  let fastTag = Tag.valueOfTagId(tagId) {
            tag = fastTag
        } else {
            tag = try Tag.valueOfNormalized(startTagName)
        }
        let el: Element
        if let attributes {
            el = Element(tag, baseUri, attributes, skipChildReserve: isBulkBuilding)
            registerPendingAttributes(el)
        } else {
            el = Element(tag, baseUri, skipChildReserve: isBulkBuilding)
        }
        markStructuralChange(el)
        try insert(el)
        return el
    }

    
    @inlinable
    func insert(_ el: Element) throws {
        try ensureCanOpenElement()
        try insertNode(el)
        try push(el)
    }
    
    @discardableResult
    func insertEmpty(_ startTag: Token.StartTag) throws -> Element {
        let hasAttributes = startTag.hasAnyAttributes()
        if hasAttributes {
            startTag.ensureAttributes()
        }
        // For unknown tags, remember this is self closing for output
        let isSelfClosing = startTag.isSelfClosing()
        let tag: Tag = try startTag.resolveTag(settings, isSelfClosing: isSelfClosing)
        let skipChildReserve = isSelfClosing || isBulkBuilding || !hasAttributes
        let el: Element
        if hasAttributes {
            if let attributes = startTag._attributes {
                if attributes.attributes.isEmpty && attributes.pendingAttributesCount == 0 {
                    el = Element(tag, baseUri, skipChildReserve: skipChildReserve)
                } else if startTag.attributesAreNormalized() || settings.preservesAttributeCase() || !startTag.hasUppercaseAttributeNames() {
                    el = Element(tag, baseUri, attributes, skipChildReserve: skipChildReserve)
                } else {
                    el = try Element(tag, baseUri, settings.normalizeAttributes(attributes), skipChildReserve: skipChildReserve)
                }
            } else {
                el = Element(tag, baseUri, skipChildReserve: skipChildReserve)
            }
        } else {
            el = Element(tag, baseUri, skipChildReserve: skipChildReserve)
        }
        if hasAttributes {
            registerPendingAttributes(el)
        }
        if let range = startTag.sourceRange {
            el.setSourceRange(range, complete: true)
        }
        try insertNode(el)
        if isSelfClosing, tag.isSelfClosing() {
            // if not acked, promulagates error
            tokeniser.acknowledgeSelfClosingFlag()
        }
        return el
    }
    
    @discardableResult
    func insertForm(_ startTag: Token.StartTag, _ onStack: Bool) throws -> FormElement {
        if startTag.hasAnyAttributes() {
            startTag.ensureAttributes()
        }
        let tag: Tag
        if settings.preservesTagCase() {
            tag = try Tag.valueOf(startTag.name(), settings)
        } else if let fastTag = Tag.valueOfTagId(startTag.tagId) {
            tag = fastTag
        } else if let normalName = startTag.normalName() {
            tag = try Tag.valueOfNormalized(normalName)
        } else {
            tag = try Tag.valueOf(startTag.name(), settings)
        }
        let el: FormElement
        if let attributes = startTag._attributes {
            el = FormElement(tag, baseUri, attributes, skipChildReserve: isBulkBuilding)
        } else {
            el = FormElement(tag, baseUri, skipChildReserve: isBulkBuilding)
        }
        if onStack {
            try ensureCanOpenElement()
        }
        setFormElement(el)
        if let range = startTag.sourceRange {
            el.setSourceRange(range, complete: false)
        }
        registerPendingAttributes(el)
        try insertNode(el)
        if (onStack) {
            try push(el)
        }
        return el
    }

    
    func insert(_ commentToken: Token.Comment) throws {
        let comment: Comment = Comment(slice: commentToken.takeDataSlice(), baseUri)
        if let range = commentToken.sourceRange {
            comment.setSourceRange(range, complete: true)
        }
        try insertNode(comment)
    }
    
    @inlinable
    func insert(_ characterToken: Token.Char) throws {
        let current = currentElement()
        let currentTag = current?._tag
        let currentTagId = currentTag?.tagId ?? .none
        let isScriptOrStyle = current?.namespace() == .html && (currentTagId == .script || currentTagId == .style)
        let fosterInserts = shouldFosterInsert(into: current)
        if isBulkBuilding,
           !tracksSourceRanges,
           !fosterInserts,
           !isScriptOrStyle,
           let current,
           let slice = characterToken.getDataSlice() {
            if let lastText = current.childNodes.last as? TextNode {
                lastText.appendSlice(slice)
                return
            }
            let node = TextNode(slice: slice, baseUri: baseUri)
            node.setParentNodeBulk(current)
            current.childNodes.append(node)
            node.setSiblingIndex(current.childNodes.count - 1)
            return
        }
        @inline(__always)
        func canCoalesceSource(_ lastRange: SourceRange?, _ newRange: SourceRange?) -> Bool {
            guard let lastRange, let newRange else { return false }
            return lastRange.end == newRange.start
        }
        let node: Node
        var useSlice: ByteSlice?
        if !tracksSourceRanges {
            useSlice = characterToken.getDataSlice()
        } else if let tokenSlice = characterToken.getDataSlice() {
            useSlice = tokenSlice
        } else if let range = characterToken.sourceRange,
                  let source = doc.sourceBuffer,
                  range.isValid,
                  range.end <= source.bytes.count {
            useSlice = ByteSlice(storage: source.storage, start: range.start, end: range.end)
        } else {
            useSlice = nil
        }
        if tracksSourceRanges, hasCompletedOpenElement, let current {
            clearCompletedSourceRanges(from: current)
        }
        let lastChild: Node?
        if let current, !fosterInserts, isBulkBuilding {
            lastChild = current.childNodes.last
        } else {
            lastChild = nil
        }
        if let lastChild {
            if let slice = useSlice {
                if isScriptOrStyle,
                   let lastData = lastChild as? DataNode,
                   (!tracksSourceRanges || canCoalesceSource(lastData.sourceRange, characterToken.sourceRange)) {
                    if tracksSourceRanges,
                       let range = characterToken.sourceRange,
                       let source = doc.sourceBuffer,
                       lastData.extendSliceFromSourceRange(source, newRange: range) {
                        lastData.setSourceRangeEnd(range.end)
                        return
                    } else {
                        lastData.appendSlice(slice)
                        if tracksSourceRanges, let range = characterToken.sourceRange {
                            lastData.setSourceRangeEnd(range.end)
                        }
                        return
                    }
                }
                if let lastText = lastChild as? TextNode,
                   (!tracksSourceRanges || canCoalesceSource(lastText.sourceRange, characterToken.sourceRange)) {
                    if tracksSourceRanges,
                       let range = characterToken.sourceRange,
                       let source = doc.sourceBuffer,
                       lastText.extendSliceFromSourceRange(source, newRange: range) {
                        lastText.setSourceRangeEnd(range.end)
                        return
                    } else {
                        lastText.appendSlice(slice)
                        if tracksSourceRanges, let range = characterToken.sourceRange {
                            lastText.setSourceRangeEnd(range.end)
                        }
                        return
                    }
                }
            } else if !tracksSourceRanges {
                if isScriptOrStyle,
                   let lastData = lastChild as? DataNode,
                   let bytes = characterToken.getData() {
                    lastData.appendBytes(bytes)
                    return
                }
                if let lastText = lastChild as? TextNode,
                   let bytes = characterToken.getData() {
                    lastText.appendBytes(bytes)
                    return
                }
            }
        }
        // characters in script and style go in as datanodes, not text nodes
        if isScriptOrStyle {
            if let slice = useSlice {
                node = DataNode(slice: slice, baseUri: baseUri)
            } else {
                try Validate.notNull(obj: characterToken.getData())
                let data = characterToken.getData()!
                node = DataNode(data, baseUri)
            }
        } else {
            if let slice = useSlice {
                node = TextNode(slice: slice, baseUri: baseUri)
            } else {
                try Validate.notNull(obj: characterToken.getData())
                let data = characterToken.getData()!
                node = TextNode(data, baseUri)
            }
        }
        if tracksSourceRanges, let range = characterToken.sourceRange {
            node.setSourceRange(range, complete: true)
        }
        if let current, !fosterInserts, isBulkBuilding, node._parentNode == nil && node._detachedParentNode == nil {
            if !tracksSourceRanges,
               let textNode = node as? TextNode,
               let lastText = current.childNodes.last as? TextNode {
                // Coalesce adjacent text nodes during bulk parsing.
                lastText.appendSlice(textNode.wholeTextSlice())
                return
            }
            current.childNodes.append(node)
            node.setParentNodeBulk(current)
            node.setSiblingIndex(current.childNodes.count - 1)
        } else if fragmentParsing, !fosterInserts, let current, node._parentNode == nil && node._detachedParentNode == nil {
            appendFragmentNode(node, to: current)
        } else if fosterInserts {
            try insertInFosterParent(node)
        } else {
            try current?.appendChild(node) // will always have a stack.
        }
    }

    
    @inlinable
    internal func insertNode(_ node: Node) throws {
        // if the stack hasn't been set up yet, elements (doctype, comments) go into the doc
        if stack.isEmpty {
            try doc.appendChild(node)
        } else if shouldFosterInsert(into: currentElement()) {
            try insertInFosterParent(node)
        } else if let current = currentElement() {
            if tracksSourceRanges, hasCompletedOpenElement {
                clearCompletedSourceRanges(from: current)
            }
            if isBulkBuilding, node._parentNode == nil && node._detachedParentNode == nil {
                node.setParentNodeBulk(current)
                current.childNodes.append(node)
                node.setSiblingIndex(current.childNodes.count - 1)
            } else if fragmentParsing, node._parentNode == nil && node._detachedParentNode == nil {
                appendFragmentNode(node, to: current)
            } else {
                try current.appendChild(node)
            }
        }
        
        // The context form lives outside the fragment. Its controls follow
        // the destination tree only after the caller inserts the nodes.
        if let formElement, formElement !== fragmentContextForm, !hasTemplateMode(),
           let control = node as? Element, control.namespace() == .html, control.tag().isFormListed() {
            formElement.addParsedControl(control)
        }
    }
    
    /// Appends a newly created fragment node to this parser's private tree.
    /// Keep fragment mutation/range bookkeeping, but reuse its known document.
    @usableFromInline
    internal func appendFragmentNode(_ node: Node, to parent: Element) {
        if constructingFragment, let element = node as? Element {
            // Mark the new detached element, but do not walk its private
            // ancestors again: each has already been dirtied on insertion.
            // No query indexes are built during the fragment parser loop.
            element.markQueryIndexesDirty()
            node.setParentNodeBulk(parent)
        } else {
            node.setOwnedParentNode(parent)
        }
        parent.childNodes.append(node)
        node.setSiblingIndex(parent.childNodes.count - 1)
        if constructingFragment, doc.sourceRangeDirty,
           doc.dirtySourceRoots[ObjectIdentifier(doc)]?.value === doc {
            // The registered document already covers this private fragment tree.
            // These are parse-time marks: stop at dirty ancestors instead of
            // walking the entire fragment depth for every inserted node.
            node.markSourceDirty(force: true, registerDirtyRoot: false)
            parent.markSourceDirty(force: true, registerDirtyRoot: false)
        } else {
            node.markSourceDirty()
            parent.markSourceDirty()
        }
        // After fragment construction, manual token processing must obey the
        // same text-predicate invalidation contract as public appendChild.
        if !constructingFragment && !parent.isInBulkBuild() {
            parent.bumpTextMutationVersion()
        }
    }

    @discardableResult
    func pop() -> Element {
        let element = stack.removeLast()
        updateStackTrackingOnPop(element)
        if tracksSourceRanges,
           let endTag = currentToken as? Token.EndTag,
           let endRange = endTag.sourceRange,
           let endName = endTag.normalName(),
           endName == (element.namespace() == .html ? element.nodeNameUTF8() : element.tagNameNormalUTF8()) {
            element.setSourceRangeEnd(endRange.end)
        }
        return element
    }
    
    @inlinable
    func push(_ element: Element) throws {
        try ensureCanOpenElement()
        stack.append(element)
        updateStackTrackingOnPush(element)
    }

    @inline(__always)
    private var canUseIncrementalStackTracking: Bool {
        return allowsIncrementalScopeTracking && (isBulkBuilding || constructingFragment)
    }

    @inline(__always)
    private func useHtmlOnlyIncrementalStackTracking() -> Bool {
        guard canUseIncrementalStackTracking else { return false }
        rebuildStackTrackingIfNeeded()
        return !hasTemplateMode() && stackForeignElementCount == 0
    }

    @inline(__always)
    private func resetStackTracking() {
        // A dirty cache also suppresses push/pop maintenance. Leave tracking
        // disabled outside trusted construction so unused stale positions
        // cannot accumulate during callback-driven or manual token streams.
        stackTrackingDirty = !canUseIncrementalStackTracking
        stackForeignElementCount = 0
        stackElementIds.removeAll(keepingCapacity: true)
        stackTagIdP.removeAll(keepingCapacity: true)
        stackInScopeBoundary.removeAll(keepingCapacity: true)
        stackListScopeBoundary.removeAll(keepingCapacity: true)
        stackTagIdButtonScopeBoundary.removeAll(keepingCapacity: true)
        stackTableScopeBoundary.removeAll(keepingCapacity: true)
        stackSpecialIndices.removeAll(keepingCapacity: true)
        stackNonLiBreakerSpecialIndices.removeAll(keepingCapacity: true)
        stackModeRelevantIndices.removeAll(keepingCapacity: true)
        stackTagIdPositions.removeAll(keepingCapacity: true)
        stackCustomNamePositions.removeAll(keepingCapacity: true)
        if stackTrackingDirty || stack.isEmpty {
            return
        }
        for (index, element) in stack.enumerated() {
            updateStackTrackingOnPush(element, index: index, allowDirty: false)
        }
    }

    @inline(__always)
    private func rebuildStackTrackingIfNeeded() {
        if stackTrackingDirty {
            resetStackTracking()
        }
    }

    /// Removes the top of the stack without invalidating tracking, so closing an element costs what it removes
    /// rather than a rebuild over the whole stack on the next scope check.
    @inline(__always)
    private func truncateStack(to newCount: Int) {
        var index = stack.count
        while index > newCount {
            index &-= 1
            updateStackTrackingOnPop(stack[index])
        }
        stack.removeSubrange(newCount..<stack.count)
    }

    @inline(__always)
    private func updateStackTrackingOnPush(_ element: Element) {
        updateStackTrackingOnPush(element, index: stack.count - 1, allowDirty: true)
    }

    @inline(__always)
    private static func isModeRelevantTagId(_ tagId: Token.Tag.TagId) -> Bool {
        switch tagId {
        case .select, .td, .th, .tr, .tbody, .thead, .tfoot, .caption, .colgroup, .table, .head, .body, .frameset, .html:
            return true
        default:
            return false
        }
    }

    @inline(__always)
    private func updateStackTrackingOnPush(_ element: Element, index: Int, allowDirty: Bool) {
        if allowDirty && stackTrackingDirty {
            return
        }
        if element.namespace() != .html {
            stackForeignElementCount &+= 1
        }
        stackElementIds.insert(ObjectIdentifier(element))
        let tagId = element._tag.tagId
        if tagId != .none {
            stackTagIdPositions[tagId, default: []].append(index)
            if tagId == .p {
                stackTagIdP.append(index)
            }
            if TagSets.inScope.containsTagId(tagId) {
                stackInScopeBoundary.append(index)
                stackTagIdButtonScopeBoundary.append(index)
            } else if tagId == .button {
                stackTagIdButtonScopeBoundary.append(index)
            }
            if TagSets.list.containsTagId(tagId) {
                stackListScopeBoundary.append(index)
            }
            if tagId == .html || tagId == .table {
                stackTableScopeBoundary.append(index)
            }
            if TagSets.special.containsTagId(tagId) {
                stackSpecialIndices.append(index)
                if !TagSets.liBreakers.containsTagId(tagId) {
                    stackNonLiBreakerSpecialIndices.append(index)
                }
            }
            if Self.isModeRelevantTagId(tagId) {
                stackModeRelevantIndices.append(index)
            }
        } else {
            let name = element.nodeNameUTF8()
            stackCustomNamePositions[name, default: []].append(index)
            if TagSets.inScope.contains(name) {
                stackInScopeBoundary.append(index)
                stackTagIdButtonScopeBoundary.append(index)
            } else if name == UTF8Arrays.button {
                stackTagIdButtonScopeBoundary.append(index)
            }
            if TagSets.list.contains(name) {
                stackListScopeBoundary.append(index)
            }
            if TagSets.tableScope.contains(name) {
                stackTableScopeBoundary.append(index)
            }
            if TagSets.special.contains(name) {
                stackSpecialIndices.append(index)
                if !TagSets.liBreakers.contains(name) {
                    stackNonLiBreakerSpecialIndices.append(index)
                }
            }
        }
    }

    @inline(__always)
    private func updateStackTrackingOnPop(_ element: Element) {
        if stackTrackingDirty {
            return
        }
        if element.namespace() != .html {
            stackForeignElementCount &-= 1
        }
        stackElementIds.remove(ObjectIdentifier(element))
        let tagId = element._tag.tagId
        if tagId != .none {
            _ = stackTagIdPositions[tagId]?.popLast()
            if tagId == .p {
                _ = stackTagIdP.popLast()
            }
            if TagSets.inScope.containsTagId(tagId) {
                _ = stackInScopeBoundary.popLast()
                _ = stackTagIdButtonScopeBoundary.popLast()
            } else if tagId == .button {
                _ = stackTagIdButtonScopeBoundary.popLast()
            }
            if TagSets.list.containsTagId(tagId) {
                _ = stackListScopeBoundary.popLast()
            }
            if tagId == .html || tagId == .table {
                _ = stackTableScopeBoundary.popLast()
            }
            if TagSets.special.containsTagId(tagId) {
                _ = stackSpecialIndices.popLast()
                if !TagSets.liBreakers.containsTagId(tagId) {
                    _ = stackNonLiBreakerSpecialIndices.popLast()
                }
            }
            if Self.isModeRelevantTagId(tagId) {
                _ = stackModeRelevantIndices.popLast()
            }
        } else {
            let name = element.nodeNameUTF8()
            _ = stackCustomNamePositions[name]?.popLast()
            if TagSets.inScope.contains(name) {
                _ = stackInScopeBoundary.popLast()
                _ = stackTagIdButtonScopeBoundary.popLast()
            } else if name == UTF8Arrays.button {
                _ = stackTagIdButtonScopeBoundary.popLast()
            }
            if TagSets.list.contains(name) {
                _ = stackListScopeBoundary.popLast()
            }
            if TagSets.tableScope.contains(name) {
                _ = stackTableScopeBoundary.popLast()
            }
            if TagSets.special.contains(name) {
                _ = stackSpecialIndices.popLast()
                if !TagSets.liBreakers.contains(name) {
                    _ = stackNonLiBreakerSpecialIndices.popLast()
                }
            }
        }
    }

    @inline(__always)
    private func lastTrackedStackPosition(for elName: [UInt8]) -> Int? {
        if let tagId = Token.Tag.tagIdForBytes(elName) {
            return stackTagIdPositions[tagId]?.last
        }
        return stackCustomNamePositions[elName]?.last
    }

    /// Returns the topmost non-li-breaker special element on the stack above index 0,
    /// or nil if none exists, in O(1) when incremental tracking is active.
    @inline(__always)
    func topNonLiBreakerSpecialElementAboveRoot() -> Element? {
        if useHtmlOnlyIncrementalStackTracking() {
            if let topIdx = stackNonLiBreakerSpecialIndices.last, topIdx > 0 {
                return stack[topIdx]
            }
            return nil
        }
        var i = stack.count
        while i > 1 {
            i &-= 1
            let el = stack[i]
            let tagId = el._tag.tagId
            if tagId != .none {
                if isSpecial(el) && !TagSets.liBreakers.containsTagId(tagId) {
                    return el
                }
            } else if isSpecial(el) && !TagSets.liBreakers.contains(el.nodeNameUTF8()) {
                return el
            }
        }
        return nil
    }

    /// O(1) target lookup for `anyOtherEndTag` / `anyOtherEndTagFast`: returns the
    /// matching element on the stack if it appears at or above the topmost special
    /// element, or nil if a special element blocks it (or it is not on the stack).
    @inline(__always)
    func findAnyOtherEndTagTarget(_ name: [UInt8], tagId: Token.Tag.TagId? = nil) -> (found: Element?, hitSpecial: Bool) {
        guard useHtmlOnlyIncrementalStackTracking() else {
            var i = stack.count
            while i > 0 {
                i &-= 1
                let node = stack[i]
                if let tagId {
                    if node._tag.tagId == tagId {
                        return (node, false)
                    }
                } else if node.nodeNameUTF8() == name {
                    return (node, false)
                }
                if isSpecial(node) {
                    return (nil, true)
                }
            }
            return (nil, false)
        }
        let targetPos = lastTrackedStackPosition(for: name)
        let specialPos = stackSpecialIndices.last
        if let targetPos {
            if let specialPos, targetPos < specialPos {
                return (nil, true)
            }
            return (stack[targetPos], false)
        }
        return (nil, specialPos != nil)
    }
    
    @inlinable
    func getStack()->Array<Element> {
        return stack
    }
    
    @discardableResult
    func onStack(_ el: Element) -> Bool {
        if canUseIncrementalStackTracking {
            rebuildStackTrackingIfNeeded()
            return stackElementIds.contains(ObjectIdentifier(el))
        }
        return lastIndexOfStackElement(el) != nil
    }
    
    private func isElementInQueue(_ queue: Array<Element?>, _ element: Element?) -> Bool {
        guard let element else { return false }
        var i = queue.count
        while i > 0 {
            i &-= 1
            if let candidate = queue[i], candidate == element {
                return true
            }
        }
        return false
    }

    @inline(__always)
    private func lastIndexOfStackName(_ elName: [UInt8]) -> Int? {
        if canUseIncrementalStackTracking {
            rebuildStackTrackingIfNeeded()
            return lastTrackedStackPosition(for: elName)
        }
        var i = stack.count
        while i > 0 {
            i &-= 1
            if stack[i].nodeNameUTF8() == elName {
                return i
            }
        }
        return nil
    }


    @inline(__always)
    private func lastIndexOfStackName(in names: ParsingStrings) -> Int? {
        var i = stack.count
        while i > 0 {
            i &-= 1
            let el = stack[i]
            let tagId = el._tag.tagId
            if tagId != .none {
                if names.containsTagId(tagId) {
                    return i
                }
                continue
            }
            if names.contains(el.nodeNameUTF8()) {
                return i
            }
        }
        return nil
    }

    @inline(__always)
    private func lastIndexOfStackName(in names: [[UInt8]]) -> Int? {
        var i = stack.count
        while i > 0 {
            i &-= 1
            if names.contains(stack[i].nodeNameUTF8()) {
                return i
            }
        }
        return nil
    }

    @inline(__always)
    private func lastIndexOfStackName(in names: Set<[UInt8]>) -> Int? {
        var i = stack.count
        while i > 0 {
            i &-= 1
            if names.contains(stack[i].nodeNameUTF8()) {
                return i
            }
        }
        return nil
    }

    @inline(__always)
    private func lastIndexOfStackElement(_ element: Element) -> Int? {
        var i = stack.count
        while i > 0 {
            i &-= 1
            if stack[i] == element {
                return i
            }
        }
        return nil
    }
    
    func getFromStack(_ elName: [UInt8]) -> Element? {
        guard let index = lastIndexOfStackName(elName) else { return nil }
        return stack[index]
    }

    /// Records the explicit closing tag for an element that remains on the HTML
    /// parser stack. `body` and `html` transition the insertion mode without
    /// being popped, so the normal pop bookkeeping cannot complete their ranges.
    @inline(__always)
    func completeSourceRangeForOpenElement(
        _ elementName: [UInt8],
        endingAt endTag: Token.EndTag
    ) {
        guard tracksSourceRanges,
              let endRange = endTag.sourceRange,
              let element = getFromStack(elementName) else {
            return
        }
        element.setSourceRangeEnd(endRange.end)
        if element.sourceRangeIsComplete {
            hasCompletedOpenElement = true
        }
    }

    
    @inlinable
    func getFromStack(_ elName: String) -> Element? {
        return getFromStack(elName.utf8Array)
    }
    
    @discardableResult
    func removeFromStack(_ el: Element) -> Bool {
        if let index = lastIndexOfStackElement(el) {
            stack.remove(at: index)
            stackTrackingDirty = true
            return true
        }
        return false
    }
    
    func popStackToClose(_ elName: [UInt8]) {
        if let index = lastIndexOfStackName(elName) {
            if index == stack.count - 1,
               tracksSourceRanges,
               let endTag = currentToken as? Token.EndTag,
               let endRange = endTag.sourceRange,
               let endName = endTag.normalName(),
               endName == elName {
                stack[index].setSourceRangeEnd(endRange.end)
            } else if index < stack.count - 1 || (currentToken as? Token.EndTag)?.sourceRange == nil {
                clearSourceRangesIfFormattingLeaked(above: index)
                markStructuralChange(stack[index])
            }
            truncateStack(to: index)
        }
    }

    
    func popStackToClose(_ elName: ParsingStrings) {
        if let index = lastIndexOfStackName(in: elName) {
            if index == stack.count - 1,
               tracksSourceRanges,
               !stack[index].sourceRangeDirty,
               let endTag = currentToken as? Token.EndTag,
               let endRange = endTag.sourceRange,
               let endName = endTag.normalName(),
               endName == stack[index].nodeNameUTF8() {
                stack[index].setSourceRangeEnd(endRange.end)
            } else if index < stack.count - 1 || (currentToken as? Token.EndTag)?.sourceRange == nil {
                clearSourceRangesIfFormattingLeaked(above: index)
                markStructuralChange(stack[index])
            }
            truncateStack(to: index)
        }
    }
    
    func popStackToClose(_ elNames: [UInt8]...) {
        popStackToClose(elNames)
    }
    
    func popStackToClose(_ elNames: [[UInt8]]) {
        if let index = lastIndexOfStackName(in: elNames) {
            clearSourceRangesIfFormattingLeaked(above: index)
            truncateStack(to: index)
        }
    }
    
    func popStackToClose(_ elNames: Set<[UInt8]>) {
        if let index = lastIndexOfStackName(in: elNames) {
            clearSourceRangesIfFormattingLeaked(above: index)
            truncateStack(to: index)
        }
    }
    
    func popStackToBefore(_ elName: [UInt8]) {
        for pos in (0..<stack.count).reversed() {
            let next: Element = stack[pos]
            if (next.nodeNameUTF8() == elName) {
                break
            } else {
                clearSourceRangesIfFormattingLeaked(from: pos)
                truncateStack(to: pos)
            }
        }
    }
    
    func clearStackToTableContext() {
        clearStackToContext(StackContexts.table)
    }
    
    func clearStackToTableBodyContext() {
        clearStackToContext(StackContexts.tableBody)
    }
    
    func clearStackToTableRowContext() {
        clearStackToContext(StackContexts.tableRow)
    }

    private func clearStackToContext(_ nodeNames: ParsingStrings) {
        let index: Int? = {
            var i = stack.count
            while i > 0 {
                i &-= 1
                let next = stack[i]
                let tagId = next._tag.tagId
                if tagId == .html || next.tagNameNormal() == "template" || (tagId != .none && nodeNames.containsTagId(tagId)) {
                    return i
                }
                let nextName = next.nodeNameUTF8()
                if nodeNames.contains(nextName) || nextName == UTF8Arrays.html || nextName == TagSets.templateUTF8 {
                    return i
                }
            }
            return nil
        }()
        
        guard let index else {
            clearSourceRangesIfFormattingLeaked(from: 0)
            truncateStack(to: 0)
            return
        }
        
        let nextIndex = stack.index(after: index)
        clearSourceRangesIfFormattingLeaked(from: nextIndex)
        truncateStack(to: nextIndex)
    }
    
    private func clearStackToContext(_ nodeNames: [UInt8]...) {
        clearStackToContext(nodeNames)
    }
    
    private func clearStackToContext(_ nodeNames: [[UInt8]]) {
        let index: Int? = {
            var i = stack.count
            while i > 0 {
                i &-= 1
                let nextName = stack[i].nodeNameUTF8()
                if nodeNames.contains(nextName) || nextName == UTF8Arrays.html || nextName == TagSets.templateUTF8 {
                    return i
                }
            }
            return nil
        }()
        
        guard let index else {
            clearSourceRangesIfFormattingLeaked(from: 0)
            truncateStack(to: 0)
            return
        }
        
        let nextIndex = stack.index(after: index)
        clearSourceRangesIfFormattingLeaked(from: nextIndex)
        truncateStack(to: nextIndex)
    }
    
    func aboveOnStack(_ el: Element) -> Element? {
        //assert(onStack(el), "Invalid parameter")
        onStack(el)
        
        guard let index = lastIndexOfStackElement(el) else {
            return nil
        }
        
        let before = stack.index(before: index)
        guard before >= stack.startIndex else {
            return nil
        }
        
        return stack[before]
    }
    
    func insertOnStackAfter(_ after: Element, _ input: Element)throws {
        guard let index = lastIndexOfStackElement(after) else {
            try Validate.fail(msg: "Element not found")
            return
        }
        
        try ensureCanOpenElement()
        stack.insert(input, at: stack.index(after: index))
        stackTrackingDirty = true
    }
    
    func replaceOnStack(_ out: Element, _ input: Element)throws {
        try stack = replaceInQueue(stack, out, input)
        stackTrackingDirty = true
    }
    
    private func replaceInQueue(_ queue: Array<Element>, _ out: Element, _ input: Element)throws->Array<Element> {
        var i = queue.count
        while i > 0 {
            i &-= 1
            if queue[i] == out {
                var queue = queue
                queue[i] = input
                return queue
            }
        }
        try Validate.fail(msg: "Element not found")
        return [] // Not reached
    }
    
    private func replaceInQueue(_ queue: Array<Element?>, _ out: Element, _ input: Element)throws->Array<Element?> {
        var queue = queue
        var i = queue.count
        while i > 0 {
            i &-= 1
            if queue[i] == out {
                queue[i] = input
                return queue
            }
        }
        try Validate.fail(msg: "Element to replace not found")
        return queue
    }
    
    func resetInsertionMode() {
        guard !stack.isEmpty else { return }
        if useHtmlOnlyIncrementalStackTracking() {
            if let pos = stackModeRelevantIndices.last, pos > 0 {
                transitionForResetInsertionMode(stack[pos], last: false)
                return
            }
            let rootNode = contextElement ?? stack[0]
            transitionForResetInsertionMode(rootNode, last: true)
            return
        }
        var last = false
        for pos in (0..<stack.count).reversed() {
            var node: Element = stack[pos]
            if (pos == 0) {
                last = true
                //Validate node
                node = contextElement ?? node
            }
            if transitionForResetInsertionMode(node, last: last) {
                break
            }
        }
    }

    @discardableResult
    @inline(__always)
    private func transitionForResetInsertionMode(_ node: Element, last: Bool) -> Bool {
        if node.namespace() == .html && node.tagNameNormal() == "template" {
            transition(templateModes.last ?? .InTemplate)
            return true
        }
        let tagId = node._tag.tagId
        switch tagId {
        case .select:
            // A nested template can reset the mode while the select is still open.
            if !last, let index = lastIndexOfStackElement(node) {
                for ancestor in stack[..<index].reversed() where ancestor.namespace() == .html {
                    if ancestor.tagNameNormal() == "template" { break }
                    if ancestor._tag.tagId == .table {
                        transition(.InSelectInTable)
                        return true
                    }
                }
            }
            transition(.InSelect)
            return true
        case .td:
            transition(HtmlTreeBuilderState.InCell)
            return true
        case .th:
            if !last {
                transition(HtmlTreeBuilderState.InCell)
                return true
            }
        case .tr:
            transition(HtmlTreeBuilderState.InRow)
            return true
        case .tbody, .thead, .tfoot:
            transition(HtmlTreeBuilderState.InTableBody)
            return true
        case .caption:
            transition(HtmlTreeBuilderState.InCaption)
            return true
        case .colgroup:
            transition(HtmlTreeBuilderState.InColumnGroup)
            return true
        case .table:
            transition(HtmlTreeBuilderState.InTable)
            return true
        case .head:
            transition(last ? .InBody : .InHead)
            return true
        case .body:
            transition(HtmlTreeBuilderState.InBody)
            return true
        case .frameset:
            transition(HtmlTreeBuilderState.InFrameset)
            return true
        case .html:
            transition(headElement == nil ? .BeforeHead : .AfterHead)
            return true
        default:
            break
        }
        if last {
            transition(HtmlTreeBuilderState.InBody)
            return true
        }
        return false
    }
    
    private func inSpecificScope(_ targetName: [UInt8], _ baseTypes: ParsingStrings, _ extraTypes: ParsingStrings? = nil) throws -> Bool {
        let targetTagId = Token.Tag.tagIdForBytes(targetName)
        var i = stack.count
        while i > 0 {
            i &-= 1
            let el = stack[i]
            if el.namespace() != .html {
                if isForeignScopeBoundary(el) { return false }
                continue
            }
            let tagId = el._tag.tagId
            if tagId != .none {
                if let targetTagId, tagId == targetTagId {
                    return true
                }
                if baseTypes.containsTagId(tagId) {
                    return false
                }
                if let extraTypes = extraTypes, extraTypes.containsTagId(tagId) {
                    return false
                }
                if targetTagId != nil {
                    continue
                }
            }
            let elName = el.nodeNameUTF8()
            if elName == targetName {
                return true
            }
            if baseTypes.contains(elName) {
                return false
            }
            if let extraTypes = extraTypes, extraTypes.contains(elName) {
                return false
            }
        }
        try Validate.fail(msg: "Should not be reachable")
        return false
    }

    
    private func inSpecificScope(_ targetNames: Set<[UInt8]>, _ baseTypes: ParsingStrings, _ extraTypes: ParsingStrings? = nil) throws -> Bool {
        var i = stack.count
        while i > 0 {
            i &-= 1
            let el = stack[i]
            if el.namespace() != .html {
                if isForeignScopeBoundary(el) { return false }
                continue
            }
            let elName = el.nodeNameUTF8()
            if targetNames.contains(elName) {
                return true
            }
            if baseTypes.contains(elName) {
                return false
            }
            if let extraTypes = extraTypes, extraTypes.contains(elName) {
                return false
            }
        }
        try Validate.fail(msg: "Should not be reachable")
        return false
    }
    
    private func inSpecificScope(_ targetNames: ParsingStrings, _ baseTypes: ParsingStrings, _ extraTypes: ParsingStrings? = nil) throws -> Bool {
        var i = stack.count
        while i > 0 {
            i &-= 1
            let el = stack[i]
            if el.namespace() != .html {
                if isForeignScopeBoundary(el) { return false }
                continue
            }
            let tagId = el._tag.tagId
            if tagId != .none {
                if targetNames.containsTagId(tagId) {
                    return true
                }
                if baseTypes.containsTagId(tagId) {
                    return false
                }
                if let extraTypes = extraTypes, extraTypes.containsTagId(tagId) {
                    return false
                }
                continue
            }
            let elName = el.nodeNameUTF8()
            if targetNames.contains(elName) {
                return true
            }
            if baseTypes.contains(elName) {
                return false
            }
            if let extraTypes = extraTypes, extraTypes.contains(elName) {
                return false
            }
        }
        try Validate.fail(msg: "Should not be reachable")
        return false
    }

    
    
    func inScope(_ targetNames: ParsingStrings) throws -> Bool {
        return try inSpecificScope(targetNames, TagSets.inScope)
    }
    
    func inScope(_ targetNames: Set<[UInt8]>) throws -> Bool {
        return try inSpecificScope(targetNames, TagSets.inScope)
    }
    
    func inScope(_ targetNames: Set<String>) throws -> Bool {
        return try inScope(Set(targetNames.map { $0.utf8Array }))
    }
    
    func inScope(_ targetName: [UInt8], _ extras: ParsingStrings? = nil) throws -> Bool {
        if extras == nil && useHtmlOnlyIncrementalStackTracking() {
            if let boundaryPos = stackInScopeBoundary.last {
                guard let targetPos = lastTrackedStackPosition(for: targetName) else {
                    return false
                }
                return targetPos >= boundaryPos
            }
        }
        return try inSpecificScope(targetName, TagSets.inScope, extras)
    }

    
    func inScope(_ targetName: String, _ extras: ParsingStrings? = nil) throws -> Bool {
        if let extras {
            return try inScope(targetName.utf8Array, extras)
        }
        return try inScope(targetName.utf8Array)
    }
    
    func inListItemScope(_ targetName: [UInt8]) throws -> Bool {
        if useHtmlOnlyIncrementalStackTracking() {
            let inScopePos = stackInScopeBoundary.last
            let listPos = stackListScopeBoundary.last
            let boundaryPos: Int?
            if let a = inScopePos, let b = listPos {
                boundaryPos = max(a, b)
            } else {
                boundaryPos = inScopePos ?? listPos
            }
            if let boundaryPos {
                guard let targetPos = lastTrackedStackPosition(for: targetName) else {
                    return false
                }
                return targetPos >= boundaryPos
            }
        }
        return try inScope(targetName, TagSets.list)
    }

    
    func inButtonScope(_ targetName: [UInt8]) throws -> Bool {
        if targetName == UTF8Arrays.p {
            return try inButtonScopePFast()
        }
        if useHtmlOnlyIncrementalStackTracking() {
            if let boundaryPos = stackTagIdButtonScopeBoundary.last {
                guard let targetPos = lastTrackedStackPosition(for: targetName) else {
                    return false
                }
                return targetPos >= boundaryPos
            }
        }
        return try inScope(targetName, TagSets.button)
    }

    
    func inButtonScope(_ targetName: String) throws -> Bool {
        return try inButtonScope(targetName.utf8Array)
    }

    @inline(__always)
    private func inButtonScopePFast() throws -> Bool {
        // Caller code can mutate open elements between manual tokens or from
        // custom settings callbacks during parsing. Consult the live stack
        // whenever this parse cannot guarantee exclusive ownership of its tags.
        if !useHtmlOnlyIncrementalStackTracking() {
            return try inScope(UTF8Arrays.p, TagSets.button)
        }
        if let lastBoundary = stackTagIdButtonScopeBoundary.last {
            guard let lastP = stackTagIdP.last else {
                return false
            }
            return lastP > lastBoundary
        }
        if let _ = stackTagIdP.last {
            return true
        }
        return try inScope(UTF8Arrays.p, TagSets.button)
    }
    
    func inTableScope(_ targetName: [UInt8]) throws -> Bool {
        if useHtmlOnlyIncrementalStackTracking() {
            if let boundaryPos = stackTableScopeBoundary.last {
                guard let targetPos = lastTrackedStackPosition(for: targetName) else {
                    return false
                }
                return targetPos >= boundaryPos
            }
        }
        return try inSpecificScope(targetName, TagSets.tableScope)
    }

    
    func inTableScope(_ targetName: String) throws -> Bool {
        return try inSpecificScope(targetName.utf8Array, TagSets.tableScope)
    }
    
    func inSelectScope(_ targetName: [UInt8]) throws -> Bool {
        let targetTagId = Token.Tag.tagIdForBytes(targetName)
        for el in stack.reversed() {
            let tagId = el._tag.tagId
            if tagId != .none {
                if let targetTagId, tagId == targetTagId {
                    return true
                }
                if !TagSets.selectScope.containsTagId(tagId) {
                    return false
                }
                if targetTagId != nil {
                    continue
                }
            }
            let elName = el.nodeNameUTF8()
            if elName == targetName {
                return true
            }
            if !TagSets.selectScope.contains(elName) {
                return false
            }
        }
        try Validate.fail(msg: "Should not be reachable")
        return false
    }
    
    func setHeadElement(_ headElement: Element) {
        self.headElement = headElement
    }
    
    func getHeadElement() -> Element? {
        return headElement
    }
    
    @inlinable
    func isFosterInserts() -> Bool {
        return fosterInserts
    }
    
    /// Only nodes that would land directly in a table, its sections or a row are
    /// fostered. Inside an already fostered element they are inserted as usual.
    func shouldFosterInsert(into target: Element?) -> Bool {
        guard fosterInserts, let target, target.namespace() == .html else { return false }
        return StackContexts.fosterTargets.contains(target.nodeNameUTF8())
    }
    
    func withFosterInserts<T>(_ fosterInserts: Bool, _ operation: () throws -> T) rethrows -> T {
        let previous = self.fosterInserts
        self.fosterInserts = fosterInserts
        defer { self.fosterInserts = previous }
        return try operation()
    }
    
    func getFormElement() -> FormElement? {
        return formElement
    }
    
    func setFormElement(_ formElement: FormElement?) {
        self.formElement = formElement
    }
    
    func newPendingTableCharacters() {
        pendingTableCharacters.removeAll(keepingCapacity: true)
    }
    
    @inline(__always)
    func appendPendingTableCharacter(_ character: PendingTableCharacter) {
        pendingTableCharacters.append(character)
    }
    
    @inline(__always)
    func pendingTableCharactersIsEmpty() -> Bool {
        return pendingTableCharacters.isEmpty
    }
    
    func takePendingTableCharacters() -> Array<PendingTableCharacter> {
        let pending = pendingTableCharacters
        pendingTableCharacters.removeAll(keepingCapacity: true)
        return pending
    }

    
    /**
     11.2.5.2 Closing elements that have implied end tags
     
     When the steps below require the UA to generate implied end tags, then, while the current node is a dd element, a
     dt element, an li element, an option element, an optgroup element, a p element, an rb element, an rp element,
     an rt element, or an rtc element,
     the UA must pop the current node off the stack of open elements.
     
     - parameter excludeTag: If a step requires the UA to generate implied end tags but lists an element to exclude from the
     process, then the UA must perform the above steps as if that element was not in the above list.
     */
    
    func generateImpliedEndTags(_ excludeTag: [UInt8]? = nil) {
        let excludeTag = excludeTag ?? []
        let excludeTagId = Token.Tag.tagIdForBytes(excludeTag)
        guard let top = currentElement() else { return }
        let topTagId = top._tag.tagId
        if let excludeTagId, topTagId != .none {
            if topTagId == excludeTagId { return }
        } else if top.tagNameNormalUTF8() == excludeTag {
            return
        }
        markStructuralChange(top)
        while let current = currentElement() {
            let tagId = current._tag.tagId
            if let excludeTagId, tagId != .none {
                guard tagId != excludeTagId else { return }
            } else {
                let nodeName = current.tagNameNormalUTF8()
                guard nodeName != excludeTag else { return }
            }
            if tagId != .none {
                guard TagSets.endTags.containsTagId(tagId) else { return }
            } else {
                guard TagSets.endTags.contains(current.tagNameNormalUTF8()) else { return }
            }
            pop()
        }
    }

    
    func isSpecial(_ el: Element) -> Bool {
        if el.namespace() != .html { return isForeignScopeBoundary(el) }
        let tagId = el._tag.tagId
        if tagId != .none {
            return TagSets.special.containsTagId(tagId)
        }
        return TagSets.special.contains(el.nodeNameUTF8())
    }

    func lastFormattingElement() -> Element? {
        return formattingElements.last ?? nil
    }

    func removeLastFormattingElement() -> Element? {
        return formattingElements.removeLast()
    }
    
    // active formatting elements
    func pushActiveFormattingElements(_ input: Element) throws {
        var numSeen = 0
        var duplicateToRemove: Int?
        for pos in (0..<formattingElements.count).reversed() {
            let el: Element? = formattingElements[pos]
            if (el == nil) { // marker
                break
            }
            
            if (isSameFormattingElement(input, el!)) {
                numSeen += 1
            }
            
            if (numSeen == 3) {
                duplicateToRemove = pos
                break
            }
        }
        let resultingCount = formattingElements.count - (duplicateToRemove == nil ? 0 : 1)
        guard resultingCount < Self.maximumOpenElementCount else {
            throw Exception.Error(
                type: .IllegalArgumentException,
                Message: "HTML parser cannot retain more than \(Self.maximumOpenElementCount) active formatting entries"
            )
        }
        if let duplicateToRemove {
            formattingElements.remove(at: duplicateToRemove)
        }
        formattingElements.append(input)
        if !formattingScopeTagNamesDirty {
            formattingScopeTagNames.insert(input.nodeNameUTF8())
        }
    }
    
    private func isSameFormattingElement(_ a: Element, _ b: Element) -> Bool {
        // same if: same namespace, tag, and attributes. Element.equals only checks tag, might in future check children
        guard a.nodeNameUTF8() == b.nodeNameUTF8(), a.namespace() == b.namespace() else {
            return false
        }
        let aAttrs = a.attributes
        let bAttrs = b.attributes
        let aEmpty = aAttrs == nil || (aAttrs!.attributes.isEmpty && aAttrs!.pendingAttributesCount == 0)
        let bEmpty = bAttrs == nil || (bAttrs!.attributes.isEmpty && bAttrs!.pendingAttributesCount == 0)
        if aEmpty || bEmpty {
            return aEmpty && bEmpty
        }
        return aAttrs!.equals(o: bAttrs!)
    }
    
    func reconstructFormattingElements() throws {
        let last: Element? = lastFormattingElement()
        if (last == nil || onStack(last!)) {
            return
        }
        
        var entry: Element? = last
        let size: Int = formattingElements.count
        var pos: Int = size - 1
        var skip: Bool = false
        while (true) {
            if (pos == 0) { // step 4. if none before, skip to 8
                skip = true
                break
            }
            pos -= 1
            entry = formattingElements[pos] // step 5. one earlier than entry
            if (entry == nil || onStack(entry!)) // step 6 - neither marker nor on stack
            {break} // jump to 8, else continue back to 4
        }
        while(true) {
            if (!skip) // step 7: on later than entry
            {
                pos += 1
                entry = formattingElements[pos]
            }
            try Validate.notNull(obj: entry) // should not occur, as we break at last element
            
            // 8. create new element from element, 9 insert into current node, onto stack
            skip = false // can only skip increment from 4.
            let newEl: Element = try insertStartTag(
                entry!.nodeNameUTF8(),
                attributes: entry!.attributes?.cloneForParserIfNonEmpty()
            )
            // newEl.namespace(entry.namespace()) // todo: namespaces
            
            // 10. replace entry with new entry
            formattingElements[pos] = newEl
            
            // 11
            if (pos == size-1) // if not last entry in list, jump to 7
            {break}
        }
    }
    
    /// A new element with the tag and attributes of `element` and no children, for the
    /// copies made by the adoption agency algorithm.
    func copyFormattingElement(_ element: Element) -> Element {
        guard let attributes = element.attributes?.cloneForParserIfNonEmpty() else {
            return Element(element.tag(), baseUri, skipChildReserve: isBulkBuilding)
        }
        let copy = Element(element.tag(), baseUri, attributes, skipChildReserve: isBulkBuilding)
        registerPendingAttributes(copy)
        return copy
    }

    func clearFormattingElementsToLastMarker() {
        while (!formattingElements.isEmpty) {
            let el: Element? = removeLastFormattingElement()
            if (el == nil) {
                break
            }
        }
        formattingScopeTagNames.removeAll(keepingCapacity: true)
        formattingScopeTagNamesDirty = !formattingElements.isEmpty
    }
    
    func removeFromActiveFormattingElements(_ el: Element?) {
        guard let index = formattingElements.lastIndex(of: el) else {
            return
        }
        
        formattingElements.remove(at: index)
    }
    
    func isInActiveFormattingElements(_ el: Element) -> Bool {
        return isElementInQueue(formattingElements, el)
    }
    
    func getActiveFormattingElement(_ nodeName: [UInt8]) -> Element? {
        if formattingScopeTagNamesDirty {
            formattingScopeTagNames.removeAll(keepingCapacity: true)
            for next in formattingElements.reversed() {
                guard let el = next else { break }
                formattingScopeTagNames.insert(el.nodeNameUTF8())
            }
            formattingScopeTagNamesDirty = false
        }
        if !formattingScopeTagNames.contains(nodeName) {
            return nil
        }
        for next in formattingElements.reversed() {
            if (next == nil) { // scope marker
                break
            } else if next!.nodeNameUTF8() == nodeName {
                return next
            }
        }
        formattingScopeTagNames.remove(nodeName)
        return nil
    }

    
    func replaceActiveFormattingElement(_ out: Element, _ input: Element) throws {
        try formattingElements = replaceInQueue(formattingElements, out, input)
        if !formattingScopeTagNamesDirty {
            formattingScopeTagNames.insert(input.nodeNameUTF8())
        }
    }

    /// Replaces `out` with `input`, which is inserted right after `bookmark`, or in the place of `out` if that is the bookmark.
    func replaceActiveFormattingElement(_ out: Element, _ input: Element, after bookmark: Element) {
        guard let bookmarkIndex = formattingElements.lastIndex(of: bookmark) else {
            removeFromActiveFormattingElements(out)
            return
        }
        if bookmark === out {
            formattingElements[bookmarkIndex] = input
        } else {
            formattingElements.insert(input, at: bookmarkIndex + 1)
            removeFromActiveFormattingElements(out)
        }
        if !formattingScopeTagNamesDirty {
            formattingScopeTagNames.insert(input.nodeNameUTF8())
        }
    }
    
    func insertMarkerToFormattingElements() throws {
        guard formattingElements.count < Self.maximumOpenElementCount else {
            throw Exception.Error(
                type: .IllegalArgumentException,
                Message: "HTML parser cannot retain more than \(Self.maximumOpenElementCount) active formatting entries"
            )
        }
        formattingElements.append(nil)
        formattingScopeTagNames.removeAll(keepingCapacity: true)
        formattingScopeTagNamesDirty = false
    }
    
    /// Drops the source ranges of the open elements from `index` to the top of the stack.
    /// The parser is moving nodes that were read inside those elements, so their
    /// source no longer matches their children and must not be reused.
    func clearSourceRanges(from index: Int) {
        guard tracksSourceRanges, index >= 0, index < stack.count else { return }
        for element in stack[index...] {
            element.sourceRange = nil
            element.sourceRangeIsComplete = false
        }
        if hasCompletedOpenElement {
            hasCompletedOpenElement = stack.contains(where: \.sourceRangeIsComplete)
        }
    }

    func clearSourceRanges(fromElement element: Element) {
        guard tracksSourceRanges else { return }
        if let index = lastIndexOfStackElement(element) {
            clearSourceRanges(from: index)
        }
        clearCompletedSourceRanges(from: element)
    }

    /// Drops completed source ranges along `node` and its ancestors when the parser
    /// mutates an element after its closing tag already finalized its range (for
    /// example, late `<head>` entries in `AfterHead`, late `<body>` content in
    /// `AfterBody`/`AfterAfterBody`, or duplicate `<html>`/`<body>` attributes).
    func clearCompletedSourceRanges(from node: Node) {
        guard tracksSourceRanges else { return }
        var current: Node? = node
        var clearedAny = false
        while let element = current {
            if element.sourceRangeIsComplete {
                element.sourceRange = nil
                element.sourceRangeIsComplete = false
                clearedAny = true
            }
            current = element.parentNode
        }
        if clearedAny, hasCompletedOpenElement {
            hasCompletedOpenElement = stack.contains(where: \.sourceRangeIsComplete)
        }
    }

    /// If implicitly popped elements above `index` remain in `formattingElements`,
    /// their unclosed start tags would leak out of any enclosing element whose raw
    /// source was reused alongside the later reconstructed formatting elements.
    @inline(__always)
    private func clearSourceRangesIfFormattingLeaked(above index: Int) {
        clearSourceRangesIfFormattingLeaked(from: index + 1)
    }

    private func clearSourceRangesIfFormattingLeaked(from poppedStart: Int) {
        guard tracksSourceRanges, poppedStart < stack.count, !formattingElements.isEmpty else {
            return
        }
        for i in poppedStart..<stack.count {
            if isInActiveFormattingElements(stack[i]) {
                clearSourceRanges(from: 0)
                markStructuralChange(stack[0])
                return
            }
        }
    }

    func insertInFosterParent(_ input: Node) throws {
        if tracksSourceRanges {
            input.sourceRange = nil
            input.sourceRangeIsComplete = false
        }
        // Fostered nodes belong to a newer template rather than the live table.
        if let templateIndex = stack.lastIndex(where: { $0.namespace() == .html && $0.tagNameNormal() == "template" }),
           templateIndex > (stack.lastIndex(where: { $0.namespace() == .html && $0.tagNameNormal() == "table" }) ?? -1) {
            clearSourceRanges(from: templateIndex + 1)
            clearCompletedSourceRanges(from: stack[templateIndex])
            if tracksSourceRanges {
                if templateIndex + 1 < stack.count {
                    markStructuralChange(stack[templateIndex + 1])
                } else {
                    markStructuralChange(stack[templateIndex])
                }
            }
            try stack[templateIndex].appendChild(input)
            return
        }
        let fosterParent: Element?
        let lastTableIndex = lastIndexOfStackName(UTF8Arrays.table)
        let lastTable: Element? = lastTableIndex.map { stack[$0] }
        // The input was read inside the table (or the open rows above it), but it
        // is placed before the table. Their source would print it a second time.
        let clearFrom = lastTableIndex ?? 1
        clearSourceRanges(from: clearFrom)
        if tracksSourceRanges, clearFrom < stack.count {
            markStructuralChange(stack[clearFrom])
        }
        var isLastTableParent: Bool = false
        if let lastTable = lastTable {
            if (lastTable.parent() != nil) {
                fosterParent = lastTable.parent()!
                isLastTableParent = true
            } else {
                fosterParent = aboveOnStack(lastTable)
            }
        } else { // no table == frag
            fosterParent = stack[0]
        }
        if let fosterParent {
            clearCompletedSourceRanges(from: fosterParent)
        }
        
        if (isLastTableParent) {
            try Validate.notNull(obj: lastTable) // last table cannot be null by this point.
            try lastTable!.before(input)
        } else {
            try fosterParent?.appendChild(input)
        }
    }
}

fileprivate func ~= (pattern: [String], value: String) -> Bool {
    return pattern.contains(value)
}
