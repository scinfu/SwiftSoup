//
//  Tokeniser.swift
//  SwiftSoup
//
//  Created by Nabil Chatbi on 19/10/16.
//

import Foundation

final class Tokeniser {
    var allowsCdata = true
    static let replacementChar: UnicodeScalar = "\u{FFFD}" // replaces null character
    // Inline "&" handling in Data/RCDATA state to avoid state transitions for character references.
    private static let notCharRefChars = ParsingStrings([UnicodeScalar.BackslashT, "\n", "\r", UnicodeScalar.BackslashF, " ", "<", UnicodeScalar.Ampersand])
    private static let notNamedCharRefChars = ParsingStrings([UTF8Arrays.equalSign, UTF8Arrays.hyphen, UTF8Arrays.underscore])
    private static let ampCodepoints: [UnicodeScalar] = [UnicodeScalar.Ampersand]
    private static let ltCodepoints: [UnicodeScalar] = [UnicodeScalar.LessThan]
    private static let gtCodepoints: [UnicodeScalar] = [UnicodeScalar.GreaterThan]
    private static let quotCodepoints: [UnicodeScalar] = [UnicodeScalar(TokeniserStateVars.quoteCodepoint)!]
    private static let aposCodepoints: [UnicodeScalar] = [UnicodeScalar(TokeniserStateVars.aposCodepoint)!]
    private static let nbspCodepoints: [UnicodeScalar] = [UnicodeScalar(TokeniserStateVars.nbspCodepoint)!]
    private static let copyCodepoints: [UnicodeScalar] = [UnicodeScalar(TokeniserStateVars.copyCodepoint)!]
    private static let regCodepoints: [UnicodeScalar] = [UnicodeScalar(TokeniserStateVars.regCodepoint)!]
    private static let tradeCodepoints: [UnicodeScalar] = [UnicodeScalar(TokeniserStateVars.tradeCodepoint)!]
    private static let replacementCodepoints: [UnicodeScalar] = [Tokeniser.replacementChar]
    private static let literalNumericCharRefCache: [[UnicodeScalar]] = {
        return (0..<256).map { [UnicodeScalar($0)!] }
    }()
    private static let htmlNumericCharRefCache: [[UnicodeScalar]] = {
        var cache = literalNumericCharRefCache
        // Cache the HTML numeric-reference result, not the input scalar. This
        // keeps short decimal and general decimal/hex paths consistent without
        // adding per-reference normalization work to the hot path.
        cache[0] = [Tokeniser.replacementChar]
        let c1Replacements: [UInt32] = [
            0x20AC, 0x0081, 0x201A, 0x0192, 0x201E, 0x2026, 0x2020, 0x2021,
            0x02C6, 0x2030, 0x0160, 0x2039, 0x0152, 0x008D, 0x017D, 0x008F,
            0x0090, 0x2018, 0x2019, 0x201C, 0x201D, 0x2022, 0x2013, 0x2014,
            0x02DC, 0x2122, 0x0161, 0x203A, 0x0153, 0x009D, 0x017E, 0x0178
        ]
        for (offset, scalar) in c1Replacements.enumerated() {
            cache[0x80 + offset] = [UnicodeScalar(scalar)!]
        }
        return cache
    }()
    private static let notCharRefAsciiTable: [Bool] = {
        var table = [Bool](repeating: false, count: 128)
        table[Int(TokeniserStateVars.tabByte)] = true // \t
        table[Int(TokeniserStateVars.newLineByte)] = true // \n
        table[Int(TokeniserStateVars.carriageReturnByte)] = true // \r
        table[Int(TokeniserStateVars.formFeedByte)] = true // \f
        table[Int(TokeniserStateVars.spaceByte)] = true // space
        table[Int(TokeniserStateVars.lessThanByte)] = true // <
        table[Int(TokeniserStateVars.ampersandByte)] = true // &
        return table
    }()

    @inline(__always)
    internal static func isNotCharRefAscii(_ byte: UInt8) -> Bool {
        return byte < TokeniserStateVars.asciiUpperLimitByte && notCharRefAsciiTable[Int(byte)]
    }

    @inline(__always)
    private static func isAsciiDigit(_ byte: UInt8) -> Bool {
        return byte >= TokeniserStateVars.zeroByte && byte <= TokeniserStateVars.nineByte
    }

    @inline(__always)
    func consumeBasicNamedEntityIfPresent() -> [UnicodeScalar]? {
        guard let b0 = reader.currentByte(), b0 < TokeniserStateVars.asciiUpperLimitByte else { return nil }
        let pos = reader.pos
        let end = reader.end
        let input = reader.input
        switch b0 {
        case TokeniserStateVars.lowerAByte: // a -> amp; / apos;
            if pos + 3 < end &&
                input[pos + 1] == TokeniserStateVars.lowerMByte && // m
                input[pos + 2] == TokeniserStateVars.lowerPByte && // p
                input[pos + 3] == TokeniserStateVars.semicolonByte {
                reader.pos = pos + 4
                return Self.ampCodepoints
            }
            if pos + 4 < end &&
                input[pos + 1] == TokeniserStateVars.lowerPByte && // p
                input[pos + 2] == TokeniserStateVars.lowerOByte && // o
                input[pos + 3] == TokeniserStateVars.lowerSByte && // s
                input[pos + 4] == TokeniserStateVars.semicolonByte {
                reader.pos = pos + 5
                return Self.aposCodepoints
            }
        case TokeniserStateVars.lowerLByte: // l -> lt;
            if pos + 2 < end &&
                input[pos + 1] == TokeniserStateVars.lowerTByte && // t
                input[pos + 2] == TokeniserStateVars.semicolonByte {
                reader.pos = pos + 3
                return Self.ltCodepoints
            }
        case TokeniserStateVars.lowerGByte: // g -> gt;
            if pos + 2 < end &&
                input[pos + 1] == TokeniserStateVars.lowerTByte && // t
                input[pos + 2] == TokeniserStateVars.semicolonByte {
                reader.pos = pos + 3
                return Self.gtCodepoints
            }
        case TokeniserStateVars.lowerQByte: // q -> quot;
            if pos + 4 < end &&
                input[pos + 1] == TokeniserStateVars.lowerUByte && // u
                input[pos + 2] == TokeniserStateVars.lowerOByte && // o
                input[pos + 3] == TokeniserStateVars.lowerTByte && // t
                input[pos + 4] == TokeniserStateVars.semicolonByte {
                reader.pos = pos + 5
                return Self.quotCodepoints
            }
        case TokeniserStateVars.lowerNByte: // n -> nbsp;
            if pos + 4 < end &&
                input[pos + 1] == TokeniserStateVars.lowerBByte && // b
                input[pos + 2] == TokeniserStateVars.lowerSByte && // s
                input[pos + 3] == TokeniserStateVars.lowerPByte && // p
                input[pos + 4] == TokeniserStateVars.semicolonByte {
                reader.pos = pos + 5
                return Self.nbspCodepoints
            }
        case TokeniserStateVars.lowerCByte: // c -> copy;
            if pos + 4 < end &&
                input[pos + 1] == TokeniserStateVars.lowerOByte && // o
                input[pos + 2] == TokeniserStateVars.lowerPByte && // p
                input[pos + 3] == TokeniserStateVars.lowerYByte && // y
                input[pos + 4] == TokeniserStateVars.semicolonByte {
                reader.pos = pos + 5
                return Self.copyCodepoints
            }
        case TokeniserStateVars.lowerRByte: // r -> reg;
            if pos + 3 < end &&
                input[pos + 1] == TokeniserStateVars.lowerEByte && // e
                input[pos + 2] == TokeniserStateVars.lowerGByte && // g
                input[pos + 3] == TokeniserStateVars.semicolonByte {
                reader.pos = pos + 4
                return Self.regCodepoints
            }
        case TokeniserStateVars.lowerTByte: // t -> trade;
            if pos + 5 < end &&
                input[pos + 1] == TokeniserStateVars.lowerRByte && // r
                input[pos + 2] == TokeniserStateVars.lowerAByte && // a
                input[pos + 3] == TokeniserStateVars.lowerDByte && // d
                input[pos + 4] == TokeniserStateVars.lowerEByte && // e
                input[pos + 5] == TokeniserStateVars.semicolonByte {
                reader.pos = pos + 6
                return Self.tradeCodepoints
            }
        default:
            break
        }
        return nil
    }

    
    // Choose the numeric-reference policy once per tokenizer, not per scalar.
    // Case-preserving HTML still uses HTML mappings; XML keeps literal values.
    private let numericCharRefCache: [[UnicodeScalar]]
    private let reader: CharacterReader // html input
    private let errors: ParseErrorList? // errors found while tokenising
    
    private var state: TokeniserState = TokeniserState.Data // current tokenisation state
    private var isDataState: Bool = true
    private var isEmitPendingFast: Bool = false
    private var emitPending: Token?  // the token we are about to emit on next read
    private var isEmitPending: Bool = false
    private var charsSlice: ByteSlice? = nil // single pending slice to avoid array allocation
    private var charsSliceFromInput: Bool = false
    private var pendingSlices = [ByteSlice]()
    private var pendingSlicesCount: Int = 0
    private var pendingCharRange: SourceRange? = nil
    private var pendingTagStartPos: Int? = nil
    private let charsBuilder: StringBuilder = StringBuilder(256) // buffers characters to output as one token, if more than one emit per read
    let dataBuffer: StringBuilder = StringBuilder(4 * 1024) // buffers data looking for </script>
    
    var tagPending: Token.Tag = Token.Tag() // tag we are building up
    let startPending: Token.StartTag  = Token.StartTag()
    let endPending: Token.EndTag  = Token.EndTag()
    let charPending: Token.Char  = Token.Char()
    let doctypePending: Token.Doctype  = Token.Doctype() // doctype building up
    let commentPending: Token.Comment  = Token.Comment() // comment building up
    private let eofToken: Token.EOF = Token.EOF()
    private var lastStartTag: [UInt8]?  // the last start tag emitted, to test appropriate end tag
    private var lastStartTagId: Token.Tag.TagId = .none
    private var rcdataEndTagLookaheadValid: Bool = false
    private var rcdataEndTagLookaheadScannedFrom: Int = 0
    private var rcdataEndTagLookaheadPos: Int? = nil
    private var selfClosingFlagAcknowledged: Bool = true
    private let lowercaseAttributeNames: Bool
    private let attributesNormalizedByDefault: Bool
    let lowercaseTagNames: Bool
    private let trackSourceRanges: Bool
    private let trackErrors: Bool
    private let isXmlParser: Bool
    let trackAttributes: Bool

    @inline(__always)
    func isTrackingSourceRanges() -> Bool {
        return trackSourceRanges
    }
    
    init(_ reader: CharacterReader, _ errors: ParseErrorList?, _ settings: ParseSettings? = nil,
         isXmlParser: Bool = false, normalizesHtmlNumericReferences: Bool = true) {
        self.isXmlParser = isXmlParser
        numericCharRefCache = normalizesHtmlNumericReferences ? Self.htmlNumericCharRefCache : Self.literalNumericCharRefCache
        self.reader = reader
        self.errors = errors
        trackErrors = errors?.getMaxSize() ?? 0 > 0
        if let settings {
            lowercaseAttributeNames = !settings.preservesAttributeCase()
            attributesNormalizedByDefault = settings.preservesAttributeCase()
            lowercaseTagNames = !settings.preservesTagCase()
            trackSourceRanges = settings.tracksSourceRanges()
            trackAttributes = settings.tracksAttributes()
        } else {
            lowercaseAttributeNames = false
            attributesNormalizedByDefault = false
            lowercaseTagNames = false
            trackSourceRanges = true
            trackAttributes = true
        }
    }

    @inline(__always)
    func matchesTagStart(_ byte: UInt8) -> Bool {
        if TokeniserStateVars.isAsciiAlpha(byte) { return true }
        guard isXmlParser else { return false }
        if byte < TokeniserStateVars.asciiUpperLimitByte {
            return byte == TokeniserStateVars.colonByte || byte == TokeniserStateVars.underscoreByte
        }
        // XML 1.0 (Fifth Edition), production [4] NameStartChar. The reader's
        // EOF/error sentinel U+FFFF is outside these ranges.
        switch reader.current().value {
        case 0xC0...0xD6, 0xD8...0xF6, 0xF8...0x2FF, 0x370...0x37D,
             0x37F...0x1FFF, 0x200C...0x200D, 0x2070...0x218F, 0x2C00...0x2FEF,
             0x3001...0xD7FF, 0xF900...0xFDCF, 0xFDF0...0xFFFD, 0x10000...0xEFFFF:
            return true
        default:
            return false
        }
    }

    @inline(__always)
    func currentByte() -> UInt8? {
        return reader.currentByte()
    }

    @inline(__always)
    @usableFromInline
    internal var readerRef: CharacterReader {
        return reader
    }

    @inline(__always)
    func markTagStart(_ pos: Int) {
        if trackSourceRanges {
            pendingTagStartPos = pos
        }
    }

    @inline(__always)
    func ensureTagStart(_ pos: Int) {
        if trackSourceRanges && pendingTagStartPos == nil {
            pendingTagStartPos = pos
        }
    }

    @inline(__always)
    func clearTagStart() {
        pendingTagStartPos = nil
    }
    
    func read() throws -> Token {
        if (!selfClosingFlagAcknowledged) {
            if trackErrors {
                error("Self closing flag not acknowledged")
            }
            selfClosingFlagAcknowledged = true
        }
        
        while (!isEmitPendingFast) {
            if isDataState {
                if trackSourceRanges {
                    repeat {
                        try readDataStateTracked()
                    } while (!isEmitPendingFast && isDataState)
                } else {
                    repeat {
                        try readDataStateFast()
                    } while (!isEmitPendingFast && isDataState)
                }
                continue
            }
            try state.read(self, reader)
        }
        
        if !charsBuilder.isEmpty {
            let str = charsBuilder.takeBuffer()
            // Clear any pending slices, as the builder takes precedence.
            charsSlice = nil
            charsSliceFromInput = false
            pendingSlices.removeAll(keepingCapacity: true)
            pendingSlicesCount = 0
            charPending.sourceRange = pendingCharRange
            pendingCharRange = nil
            return charPending.data(str)
        } else if let slice = charsSlice {
            charsSlice = nil
            charsSliceFromInput = false
            charPending.sourceRange = pendingCharRange
            pendingCharRange = nil
            return charPending.data(slice)
        } else if !pendingSlices.isEmpty {
            if pendingSlices.count == 1 {
                let slice = pendingSlices[0]
                pendingSlices.removeAll(keepingCapacity: true)
                pendingSlicesCount = 0
                charPending.sourceRange = pendingCharRange
                pendingCharRange = nil
                return charPending.data(slice)
            } else {
                // Combine all the pending slices in one allocation.
                let totalCount = pendingSlicesCount
                if totalCount > 0 {
                    var combined = [UInt8](repeating: 0, count: totalCount)
                    var offset = 0
                    combined.withUnsafeMutableBufferPointer { dst in
                        guard let dstBase = dst.baseAddress else { return }
                        for slice in pendingSlices {
                            let count = slice.count
                            if count == 0 { continue }
                            slice.withUnsafeBufferPointer { src in
                                guard let srcBase = src.baseAddress else { return }
                                dstBase.advanced(by: offset).update(from: srcBase, count: count)
                            }
                            offset += count
                        }
                    }
                    pendingSlices.removeAll(keepingCapacity: true)
                    pendingSlicesCount = 0
                    charPending.sourceRange = pendingCharRange
                    pendingCharRange = nil
                    return charPending.data(combined)
                } else {
                    var combined = [UInt8]()
                    combined.reserveCapacity(totalCount)
                    for slice in pendingSlices {
                        combined.append(contentsOf: slice)
                    }
                    pendingSlices.removeAll(keepingCapacity: true)
                    pendingSlicesCount = 0
                    charPending.sourceRange = pendingCharRange
                    pendingCharRange = nil
                    return charPending.data(combined)
                }
            }
        } else {
            isEmitPending = false
            isEmitPendingFast = false
            pendingCharRange = nil
            return emitPending!
        }
    }

    
    func emit(_ token: Token) throws {
        try Validate.isFalse(val: isEmitPending, msg: "There is an unread token pending!")
        
        emitPending = token
        isEmitPending = true
        isEmitPendingFast = true
        
        if (token.type == Token.TokenType.StartTag) {
            let startTag: Token.StartTag  = token as! Token.StartTag
            if startTag.tagId == .none {
                _ = startTag.normalNameSlice()
            }
            if startTag.tagId != .none {
                lastStartTagId = startTag.tagId
                lastStartTag = nil
            } else {
                lastStartTagId = .none
                lastStartTag = try startTag.name()
            }
            rcdataEndTagLookaheadValid = false
            if (startTag._selfClosing) {
                selfClosingFlagAcknowledged = false
            }
        } else if token.type == Token.TokenType.EndTag {
            let endTag: Token.EndTag = token as! Token.EndTag
            if endTag.tagId == .none {
                _ = endTag.normalNameSlice()
            }
            if trackErrors {
            if endTag.hasAnyAttributes() {
                endTag.ensureAttributes()
                if !(endTag._attributes?.attributes.isEmpty ?? true) {
                    error("Attributes incorrectly present on end tag")
                }
            }
            }
        }
    }


    @inline(__always)
    func emitEOF() throws {
        try emit(eofToken.reset())
    }

    @inline(__always)
    private func consumeDataTracked() -> ByteSlice {
        return reader.consumeDataSlice()
    }

    @inline(__always)
    private func readDataStateTracked() throws {
        if reader.pos < reader.end {
            let first = reader.input[reader.pos]
            if first == TokeniserStateVars.ampersandByte ||
                first == TokeniserStateVars.lessThanByte ||
                first == TokeniserStateVars.nullByte {
                try handleDataStateDelimiterTracked()
                return
            }
        }
        let dataStart = reader.pos
        let data = consumeDataTracked()
        if !data.isEmpty {
            let dataEnd = reader.pos
            emitRaw(data, start: dataStart, end: dataEnd)
            return
        }
        if reader.pos >= reader.end {
            try emitEOF()
            return
        }
        try handleDataStateDelimiterTracked()
    }

    @inline(__always)
    private func handleDataStateDelimiterTracked() throws {
        let byte = reader.input[reader.pos]
        switch byte {
        case TokeniserStateVars.ampersandByte: // "&"
            reader.advanceAscii()
            try readCharacterReference(.Data)
            return
        case TokeniserStateVars.lessThanByte: // "<"
            markTagStart(reader.pos)
            reader.advanceAscii()
            if reader.pos >= reader.end {
                error(.Data)
                clearTagStart()
                emit(UnicodeScalar.LessThan)
                transition(.Data)
                return
            }
            let next = reader.input[reader.pos]
            if matchesTagStart(next) {
                if try TokeniserState.readTagNameFromTagOpen(self, reader, true) {
                    return
                }
                return
            }
            switch next {
            case TokeniserStateVars.bangByte: // "!"
                advanceTransitionAscii(.MarkupDeclarationOpen)
            case TokeniserStateVars.slashByte: // "/"
                reader.advanceAscii()
                if reader.isEmpty() {
                    eofError(.Data)
                    clearTagStart()
                    emit(UTF8Arrays.endTagStart)
                    transition(.Data)
                    return
                }
                let endByte = reader.currentByte()!
                if matchesTagStart(endByte) {
                    _ = try TokeniserState.readTagNameFromTagOpen(self, reader, false)
                    return
                } else if endByte == TokeniserStateVars.greaterThanByte {
                    error(.Data)
                    clearTagStart()
                    advanceTransition(.Data)
                } else {
                    error(.Data)
                    clearTagStart()
                    advanceTransition(.BogusComment)
                }
            case TokeniserStateVars.questionMarkByte: // "?"
                advanceTransitionAscii(.BogusComment)
            default:
                error(.Data)
                emit(UnicodeScalar.LessThan)
                transition(.Data)
            }
        case TokeniserStateVars.nullByte:
            error(.Data)
            reader.advanceAscii()
            emit(TokeniserStateVars.nullScalr)
        default:
            break
        }
    }

    @inline(__always)
    private func readDataStateFast() throws {
        if reader.pos >= reader.end {
            try emitEOF()
            return
        }
        let first = reader.input[reader.pos]
        if first == TokeniserStateVars.ampersandByte ||
            first == TokeniserStateVars.lessThanByte ||
            first == TokeniserStateVars.nullByte {
            try handleDataStateDelimiter()
            return
        }
        let data = reader.consumeDataSlice()
        if !data.isEmpty {
            emitInputSlice(data)
            return
        }
        if reader.pos >= reader.end {
            try emitEOF()
            return
        }
        try handleDataStateDelimiter()
    }

    @inline(__always)
    private func handleDataStateDelimiter() throws {
        let byte = reader.input[reader.pos]
        switch byte {
        case TokeniserStateVars.ampersandByte: // "&"
            reader.advanceAscii()
            try TokeniserState.readCharRef(self, .Data)
            return
        case TokeniserStateVars.lessThanByte: // "<"
            reader.advanceAscii()
            if reader.pos >= reader.end {
                error(.Data)
                emit(UnicodeScalar.LessThan)
                transition(.Data)
                return
            }
            let next = reader.input[reader.pos]
            if matchesTagStart(next) {
                if try TokeniserState.readTagNameFromTagOpen(self, reader, true) {
                    return
                }
                return
            }
            switch next {
            case TokeniserStateVars.bangByte: // "!"
                advanceTransitionAscii(.MarkupDeclarationOpen)
            case TokeniserStateVars.slashByte: // "/"
                reader.advanceAscii()
                if reader.isEmpty() {
                    eofError(.Data)
                    emit(UTF8Arrays.endTagStart)
                    transition(.Data)
                    return
                }
                let endByte = reader.currentByte()!
                if matchesTagStart(endByte) {
                    _ = try TokeniserState.readTagNameFromTagOpen(self, reader, false)
                    return
                } else if endByte == TokeniserStateVars.greaterThanByte {
                    error(.Data)
                    advanceTransition(.Data)
                } else {
                    error(.Data)
                    advanceTransition(.BogusComment)
                }
            case TokeniserStateVars.questionMarkByte: // "?"
                advanceTransitionAscii(.BogusComment)
            default:
                error(.Data)
                emit(UnicodeScalar.LessThan)
                transition(.Data)
            }
        case TokeniserStateVars.nullByte:
            error(.Data)
            reader.advanceAscii()
            emit(TokeniserStateVars.nullScalr)
        default:
            break
        }
    }

    /// Only contiguous mapped input may supply original text spelling.
    /// An unmapped/synthetic emission poisons the range until the token flushes.
    @inline(__always)
    private func appendedSourceRange(
        start: Int, end: Int, previous: SourceRange?, hadCharacters: Bool
    ) -> SourceRange? {
        guard trackSourceRanges, start >= 0, end >= start, end <= reader.end else { return nil }
        if !hadCharacters { return SourceRange(start: start, end: end) }
        guard let previous, previous.end == start else { return nil }
        return SourceRange(start: previous.start, end: end)
    }

    /// The caller has consumed `&`. Data and RCDATA references share the same
    /// source mapping even when decoding buffers multiple scalars or slices.
    @inline(__always)
    func readCharacterReference(_ advance: TokeniserState) throws {
        guard trackSourceRanges else {
            try TokeniserState.readCharRef(self, advance)
            return
        }
        let start = reader.pos - 1
        let previousRange = pendingCharRange
        let hadCharacters = !charsBuilder.isEmpty || charsSlice != nil || !pendingSlices.isEmpty
        try TokeniserState.readCharRef(self, advance)
        pendingCharRange = appendedSourceRange(
            start: start, end: reader.pos, previous: previousRange, hadCharacters: hadCharacters
        )
    }

    @inline(__always)
    func emitRaw(_ str: ByteSlice, start: Int, end: Int) {
        let range = appendedSourceRange(
            start: start, end: end, previous: pendingCharRange,
            hadCharacters: !charsBuilder.isEmpty || charsSlice != nil || !pendingSlices.isEmpty
        )
        emitInputSlice(str)
        pendingCharRange = range
    }

    @inline(__always)
    func emitRaw(_ str: ByteSlice) {
        pendingCharRange = nil
        emitInputSlice(str)
    }
    
    @inline(__always)
    private func emitInputSlice(_ str: ByteSlice) {
        if pendingCharRange != nil, (!charsBuilder.isEmpty || charsSlice != nil || !pendingSlices.isEmpty) {
            pendingCharRange = nil
        }
        if !charsBuilder.isEmpty {
            charsBuilder.append(str)
            return
        }
        if let existing = charsSlice {
            if charsSliceFromInput, existing.end == str.start {
                charsSlice = reader.slice(existing.start, str.end)
                return
            }
            if pendingSlices.isEmpty {
                pendingSlices.append(existing)
                pendingSlicesCount = existing.count
            }
            pendingSlices.append(str)
            pendingSlicesCount &+= str.count
            charsSlice = nil
            charsSliceFromInput = false
        } else if pendingSlices.isEmpty {
            charsSlice = str
            charsSliceFromInput = true
        } else {
            pendingSlices.append(str)
            pendingSlicesCount &+= str.count
        }
    }

    func emit(_ str: ByteSlice) {
        if pendingCharRange != nil, (!charsBuilder.isEmpty || charsSlice != nil || !pendingSlices.isEmpty) {
            pendingCharRange = nil
        }
        if !charsBuilder.isEmpty {
            charsBuilder.append(str)
            return
        }
        if let existing = charsSlice {
            if pendingSlices.isEmpty {
                pendingSlices.append(existing)
                pendingSlicesCount = existing.count
            }
            pendingSlices.append(str)
            pendingSlicesCount &+= str.count
            charsSlice = nil
            charsSliceFromInput = false
        } else if pendingSlices.isEmpty {
            charsSlice = str
            charsSliceFromInput = false
        } else {
            pendingSlices.append(str)
            pendingSlicesCount &+= str.count
        }
    }
    
    func emit(_ str: [UInt8]) {
        emit(ByteSlice.fromArray(str))
    }

    func emit(_ str: ArraySlice<UInt8>) {
        emit(ByteSlice.fromArraySlice(str))
    }
    
    func emit(_ str: String) {
        pendingCharRange = nil
        if !charsBuilder.isEmpty {
            charsBuilder.append(str)
            return
        }
        emit(str.utf8Array)
    }
    
    //    func emit(_ chars: [UInt8]) {
    //        emit(String(chars.map {Character($0)}))
    //    }
    
    //    func emit(_ codepoints: [Int]) {
    //        emit(String(codepoints, 0, codepoints.length));
    //    }
    
    @inline(__always)
    private func ensureCharsBuilderForAppend() {
        if let existing = charsSlice {
            charsBuilder.append(existing)
            charsSlice = nil
            charsSliceFromInput = false
        }
        if !pendingSlices.isEmpty {
            for slice in pendingSlices {
                charsBuilder.append(slice)
            }
            pendingSlices.removeAll()
            pendingSlicesCount = 0
        }
    }

    func emit(_ c: UnicodeScalar) {
        pendingCharRange = nil
        let val = c.value
        if val < Int(TokeniserStateVars.asciiUpperLimitByte) {
            emitByte(UInt8(val))
            return
        }
        ensureCharsBuilderForAppend()
        charsBuilder.appendCodePoint(c)
    }

    @inline(__always)
    func emitByte(_ byte: UInt8) {
        pendingCharRange = nil
        ensureCharsBuilderForAppend()
        charsBuilder.append(byte)
    }
    
    func emit(_ c: [UnicodeScalar]) {
        pendingCharRange = nil
        guard !c.isEmpty else { return }
        ensureCharsBuilderForAppend()
        for scalar in c {
            charsBuilder.appendCodePoint(scalar)
        }
    }
    
    func getState() -> TokeniserState {
        return state
    }
    
    func transition(_ state: TokeniserState) {
        self.state = state
        isDataState = state == .Data
    }
    
    func advanceTransition(_ state: TokeniserState) {
        reader.advance()
        self.state = state
        isDataState = state == .Data
    }
    
    @inline(__always)
    func advanceTransitionAscii(_ state: TokeniserState) {
        reader.advanceAscii()
        self.state = state
        isDataState = state == .Data
    }
    
    func acknowledgeSelfClosingFlag() {
        selfClosingFlagAcknowledged = true
    }
    
    func consumeCharacterReference(_ additionalAllowedCharacter: UnicodeScalar?, _ inAttribute: Bool) throws -> [UnicodeScalar]? {
        if (reader.isEmpty()) {
            return nil
        }
        if let allowed = additionalAllowedCharacter, let byte = reader.currentByte(), byte < TokeniserStateVars.asciiUpperLimitByte {
            if allowed.value == UInt32(byte) {
                return nil
            }
        } else if (additionalAllowedCharacter != nil && additionalAllowedCharacter == reader.current()) {
            return nil
        }
        if let byte = reader.currentByte(), byte < TokeniserStateVars.asciiUpperLimitByte {
            if Tokeniser.isNotCharRefAscii(byte) {
                return nil
            }
        } else if (reader.matchesAny(Tokeniser.notCharRefChars)) {
            return nil
        }

        if let b = reader.currentByte(),
           b == TokeniserStateVars.hashByte {
            let start = reader.pos
            var i = start &+ 1
            let end = reader.end
            if i >= end {
                characterReferenceError("numeric reference with no numerals")
                return nil
            }
            var isHexMode = false
            let first = reader.input[i]
            if first == TokeniserStateVars.lowerXByte || first == TokeniserStateVars.upperXByte {
                isHexMode = true
                i &+= 1
            }
            if !isHexMode {
                let maxIndex = end &- 1
                if i <= maxIndex {
                    let d1 = reader.input[i]
                    if d1 >= TokeniserStateVars.zeroByte && d1 <= TokeniserStateVars.nineByte {
                        if i + 1 <= maxIndex {
                            let d2 = reader.input[i + 1]
                            if d2 >= TokeniserStateVars.zeroByte && d2 <= TokeniserStateVars.nineByte {
                                if i + 2 <= maxIndex {
                                    let d3 = reader.input[i + 2]
                                    if d3 == TokeniserStateVars.semicolonByte {
                                        let value = Int(d1 - TokeniserStateVars.zeroByte) * 10 + Int(d2 - TokeniserStateVars.zeroByte)
                                        reader.pos = i + 2
                                        reader.advanceAscii()
                                        return numericCharRefCache[value]
                                    }
                                    if d3 >= TokeniserStateVars.zeroByte && d3 <= TokeniserStateVars.nineByte, i + 3 <= maxIndex,
                                       reader.input[i + 3] == TokeniserStateVars.semicolonByte {
                                        let value = Int(d1 - TokeniserStateVars.zeroByte) * 100 +
                                            Int(d2 - TokeniserStateVars.zeroByte) * 10 +
                                            Int(d3 - TokeniserStateVars.zeroByte)
                                        reader.pos = i + 3
                                        reader.advanceAscii()
                                        if value < 256 {
                                            return numericCharRefCache[value]
                                        }
                                        return [UnicodeScalar(value)!]
                                    }
                                }
                            } else if d2 == TokeniserStateVars.semicolonByte {
                                let value = Int(d1 - TokeniserStateVars.zeroByte)
                                reader.pos = i + 1
                                reader.advanceAscii()
                                return numericCharRefCache[value]
                            }
                        }
                    }
                }
            }
            let base = isHexMode ? 16 : 10
            var value = 0
            var consumed = false
            var overflow = false
            while i < end {
                let byte = reader.input[i]
                if byte >= TokeniserStateVars.asciiUpperLimitByte { break }
                let digit: Int
                if byte >= 48 && byte <= 57 {
                    digit = Int(byte - 48)
                } else if isHexMode && byte >= 65 && byte <= 70 {
                    digit = 10 + Int(byte - 65)
                } else if isHexMode && byte >= 97 && byte <= 102 {
                    digit = 10 + Int(byte - 97)
                } else {
                    break
                }
                consumed = true
                if !overflow {
                    if value > (Int.max - digit) / base {
                        overflow = true
                    } else {
                        value = value * base + digit
                    }
                }
                i &+= 1
            }
            if !consumed {
                characterReferenceError("numeric reference with no numerals")
                return nil
            }
            reader.pos = i
            if let endByte = reader.currentByte(), endByte == TokeniserStateVars.semicolonByte {
                reader.advanceAscii()
            } else {
                characterReferenceError("missing semicolon")
            }
            let charval = overflow ? -1 : value
            if (charval == -1 ||
                (charval >= TokeniserStateVars.utf16SurrogateMin && charval <= TokeniserStateVars.utf16SurrogateMax) ||
                charval > TokeniserStateVars.unicodeMaxScalar) {
                characterReferenceError("character outside of valid range")
                return Self.replacementCodepoints
            }
            if charval >= 0, charval < 256 {
                return numericCharRefCache[charval]
            }
            return [UnicodeScalar(charval)!]
        }

        if let points = consumeBasicNamedEntityIfPresent() { return points }

        let start = reader.pos
        let name: ByteSlice
        if isXmlParser {
            name = reader.consumeLetterThenDigitSequenceSlice()
        } else {
            // Names in the HTML entity table contain only ASCII letters and digits.
            while let byte = reader.currentByte(), TokeniserStateVars.isAsciiAlpha(byte) || Self.isAsciiDigit(byte) {
                reader.advanceAscii()
            }
            guard reader.pos > start else { return nil }
            // An alphanumeric query key immediately followed by '=' cannot
            // decode in an attribute, including any shorter legacy prefix.
            if inAttribute && reader.currentByte() == TokeniserStateVars.equalSignByte {
                reader.pos = start
                return nil
            }
            name = reader.slice(start, reader.pos)
        }
        let terminated = reader.currentByte() == TokeniserStateVars.semicolonByte
        var points = Entities.lookupNamedEntity(name, allowExtended: terminated)
        if points == nil, !isXmlParser {
            // Only legacy names can match before the end of this alphanumeric
            // run. Bound the search by the entity table, even for very long input.
            var length = min(name.count - 1, Entities.maxLegacyNameLength)
            while length > 0 {
                if let prefix = Entities.lookupNamedEntity(name[0..<length], allowExtended: false) {
                    points = prefix
                    reader.pos = start + length
                    break
                }
                length -= 1
            }
        }
        guard let points else {
            reader.pos = start
            if terminated && !name.isEmpty {
                characterReferenceError("invalid named reference '\(name)'")
            }
            return nil
        }
        if reader.currentByte() == TokeniserStateVars.semicolonByte {
            reader.advanceAscii()
        } else {
            // In attributes, an ASCII alphanumeric or '=' after an unterminated
            // name makes the whole reference literal.
            if inAttribute, let next = reader.currentByte(),
               TokeniserStateVars.isAsciiAlpha(next) || Self.isAsciiDigit(next) || next == TokeniserStateVars.equalSignByte ||
               (isXmlParser && (reader.matchesLetter() || reader.matchesDigit() || reader.matchesAny(Self.notNamedCharRefChars))) {
                reader.pos = start
                return nil
            }
            characterReferenceError("missing semicolon")
        }
        return points
    }


    
    @discardableResult
    @inlinable
    func createTagPending(_ start: Bool) -> Token.Tag {
        if start {
            startPending.reset()
            tagPending = startPending
        } else {
            endPending.reset()
            tagPending = endPending
        }
        tagPending.setLowercaseAttributeNames(lowercaseAttributeNames)
        tagPending.setAttributesNormalized(attributesNormalizedByDefault || lowercaseAttributeNames)
        return tagPending
    }
    
    @inlinable
    func emitTagPending() throws {
        finaliseAttributeName()
        try tagPending.finaliseTag()
        if trackSourceRanges, let start = pendingTagStartPos {
            tagPending.sourceRange = SourceRange(start: start, end: reader.pos)
        } else {
            tagPending.sourceRange = nil
        }
        pendingTagStartPos = nil
        try emit(tagPending)
    }

    @inline(__always)
    func finaliseAttributeName() {
        if tagPending.finaliseAttributeName() && trackErrors {
            error("Duplicate attribute")
        }
    }
    
    func createCommentPending() {
        commentPending.reset()
    }
    
    func emitCommentPending() throws {
        if trackSourceRanges, let start = pendingTagStartPos {
            commentPending.sourceRange = SourceRange(start: start, end: reader.pos)
        } else {
            commentPending.sourceRange = nil
        }
        pendingTagStartPos = nil
        try emit(commentPending)
    }
    
    func createDoctypePending() {
        doctypePending.reset()
    }
    
    func emitDoctypePending() throws {
        if trackSourceRanges, let start = pendingTagStartPos {
            doctypePending.sourceRange = SourceRange(start: start, end: reader.pos)
        } else {
            doctypePending.sourceRange = nil
        }
        pendingTagStartPos = nil
        try emit(doctypePending)
    }
    
    func createTempBuffer() {
        Token.reset(dataBuffer)
    }
    
    func isAppropriateEndTagToken()throws->Bool {
        if lastStartTagId != .none {
            if tagPending.tagId == .none, let nameSlice = tagPending.normalNameSlice() {
                tagPending.setTagIdFromSlice(nameSlice)
            }
            if tagPending.tagId != .none {
                return tagPending.tagId == lastStartTagId
            }
            if let lastName = Token.Tag.tagIdName(lastStartTagId) {
                if let slice = tagPending.tagNameSlice() {
                    return Tokeniser.equalsIgnoreCase(slice, lastName)
                }
                let s = try tagPending.name()
                return s.equalsIgnoreCase(string: lastName)
            }
            return false
        }
        if let lastStartTag {
            if let slice = tagPending.tagNameSlice() {
                return Tokeniser.equalsIgnoreCase(slice, lastStartTag)
            }
            let s = try tagPending.name()
            return s.equalsIgnoreCase(string: lastStartTag)
        }
        return false
    }
    
    func appropriateEndTagName() -> [UInt8]? {
        if lastStartTagId != .none {
            return Token.Tag.tagIdName(lastStartTagId)
        }
        if (lastStartTag == nil) {
            return nil
        }
        return lastStartTag
    }

    /// Cached forward scan for `</<endTagName>` inside RCDATA so repeated `<a`
    /// sequences do not rescan the rest of the document in O(N^2).
    @inline(__always)
    func hasAppropriateEndTagAhead(_ endTagName: [UInt8]) -> Bool {
        let currentPos = reader.pos
        if rcdataEndTagLookaheadValid {
            if let cachedPos = rcdataEndTagLookaheadPos {
                if cachedPos >= currentPos && currentPos >= rcdataEndTagLookaheadScannedFrom {
                    return true
                }
            } else if currentPos >= rcdataEndTagLookaheadScannedFrom {
                return false
            }
        }
        let matchPos = reader.firstIndexAsciiCaseInsensitive(prefix: UTF8Arrays.endTagStart, suffix: endTagName)
        rcdataEndTagLookaheadValid = true
        rcdataEndTagLookaheadScannedFrom = currentPos
        rcdataEndTagLookaheadPos = matchPos
        return matchPos != nil
    }

    @inline(__always)
    private static func equalsIgnoreCase(_ lhs: ByteSlice, _ rhs: [UInt8]) -> Bool {
        if lhs.count != rhs.count {
            return false
        }
        var i = lhs.startIndex
        for b in rhs {
            let l = lhs[i]
            let lowerL = (l >= 65 && l <= 90) ? l &+ 32 : l
            let lowerR = (b >= 65 && b <= 90) ? b &+ 32 : b
            if lowerL != lowerR {
                return false
            }
            i = lhs.index(after: i)
        }
        return true
    }
    
    func error(_ state: TokeniserState) {
        if !trackErrors {
            return
        }
        if (errors != nil && errors!.canAddError()) {
            errors?.add(ParseError(reader.getPos(), "Unexpected character '\(String(reader.current()))' in input state [\(state.description)]"))
        }
    }
    
    func eofError(_ state: TokeniserState) {
        if !trackErrors {
            return
        }
        if (errors != nil && errors!.canAddError()) {
            errors?.add(ParseError(reader.getPos(), "Unexpectedly reached end of file (EOF) in input state [\(state.description)]"))
        }
    }
    
    private func characterReferenceError(_ message: String) {
        if !trackErrors {
            return
        }
        if (errors != nil && errors!.canAddError()) {
            errors?.add(ParseError(reader.getPos(), "Invalid character reference: \(message)"))
        }
    }
    
    private func error(_ errorMsg: String) {
        if !trackErrors {
            return
        }
        if (errors != nil && errors!.canAddError()) {
            errors?.add(ParseError(reader.getPos(), errorMsg))
        }
    }
    
    func currentNodeInHtmlNS() -> Bool {
        // todo: implement namespaces correctly
        return true
        // Element currentNode = currentNode()
        // return currentNode != null && currentNode.namespace().equals("HTML")
    }
    
    /**
     Utility method to consume reader and unescape entities found within.
     - parameter inAttribute:
     - returns: unescaped string from reader
     */
    func unescapeEntities(_ inAttribute: Bool) throws -> [UInt8] {
        let builder: StringBuilder = StringBuilder()
        while (!reader.isEmpty()) {
            builder.append(reader.consumeToAnyOfOneSlice(TokeniserStateVars.ampersandByte))
            if reader.matches(UnicodeScalar.Ampersand) {
                reader.consume()
                if let c = try consumeCharacterReference(nil, inAttribute) {
                    if c.isEmpty {
                        builder.append(UnicodeScalar.Ampersand)
                    } else {
                        builder.appendCodePoint(c[0])
                        if (c.count == 2) {
                            builder.appendCodePoint(c[1])
                        }
                    }
                } else {
                    builder.append(UnicodeScalar.Ampersand)
                }
            }
        }
        return Array(builder.buffer)
    }
}
