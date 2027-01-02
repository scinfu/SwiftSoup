//
//  StringUtil.swift
//  SwifSoup
//
//  Created by Nabil Chatbi on 20/04/16.
//

#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

import Foundation

/**
 * A minimal String utility class. Designed for internal SwiftSoup use only.
 */
open class StringUtil {
    @inline(__always)
    static func isAscii(_ bytes: [UInt8]) -> Bool {
        for b in bytes where b >= 128 {
            return false
        }
        return true
    }

    @inline(__always)
    static func isAscii(_ bytes: ArraySlice<UInt8>) -> Bool {
        for b in bytes where b >= 128 {
            return false
        }
        return true
    }

    @inline(__always)
    static func isAscii(_ bytes: ByteSlice) -> Bool {
        for b in bytes where b >= 128 {
            return false
        }
        return true
    }

    /// Lowercases an attribute value for case-insensitive comparison. This has to give the same
    /// result for the value in the document and for the operand of a selector, so letters
    /// outside ASCII are lowercased as well.
    static func lowercasedAttributeValue(_ value: ByteSlice) -> ByteSlice {
        if isAscii(value) {
            return value.lowercased()
        }
        let lowered = value.withUnsafeBytes { String(decoding: $0, as: UTF8.self) }.lowercased()
        return ByteSlice.fromArray(lowered.utf8Array)
    }

    @inline(__always)
    static func hasPrefixIgnoreCaseAscii(_ bytes: [UInt8], _ prefix: [UInt8]) -> Bool {
        if prefix.count > bytes.count { return false }
        var i = 0
        while i < prefix.count {
            if Attributes.asciiLowercase(bytes[i]) != Attributes.asciiLowercase(prefix[i]) {
                return false
            }
            i &+= 1
        }
        return true
    }

    @inline(__always)
    static func hasPrefixIgnoreCaseAscii(_ bytes: ByteSlice, _ prefix: [UInt8]) -> Bool {
        if prefix.count > bytes.count { return false }
        var i = 0
        while i < prefix.count {
            if Attributes.asciiLowercase(bytes[i]) != Attributes.asciiLowercase(prefix[i]) {
                return false
            }
            i &+= 1
        }
        return true
    }

    @inline(__always)
    static func hasPrefixLowercaseAscii(_ bytes: [UInt8], _ lowerPrefix: [UInt8]) -> Bool {
        if lowerPrefix.count > bytes.count { return false }
        var i = 0
        while i < lowerPrefix.count {
            if Attributes.asciiLowercase(bytes[i]) != lowerPrefix[i] {
                return false
            }
            i &+= 1
        }
        return true
    }

    @inline(__always)
    static func hasPrefixLowercaseAscii(_ bytes: ByteSlice, _ lowerPrefix: [UInt8]) -> Bool {
        if lowerPrefix.count > bytes.count { return false }
        var i = 0
        while i < lowerPrefix.count {
            if Attributes.asciiLowercase(bytes[i]) != lowerPrefix[i] {
                return false
            }
            i &+= 1
        }
        return true
    }

    @inline(__always)
    static func hasSuffixIgnoreCaseAscii(_ bytes: [UInt8], _ suffix: [UInt8]) -> Bool {
        if suffix.count > bytes.count { return false }
        let offset = bytes.count - suffix.count
        var i = 0
        while i < suffix.count {
            if Attributes.asciiLowercase(bytes[offset + i]) != Attributes.asciiLowercase(suffix[i]) {
                return false
            }
            i &+= 1
        }
        return true
    }

    @inline(__always)
    static func hasSuffixIgnoreCaseAscii(_ bytes: ByteSlice, _ suffix: [UInt8]) -> Bool {
        if suffix.count > bytes.count { return false }
        let offset = bytes.count - suffix.count
        var i = 0
        while i < suffix.count {
            if Attributes.asciiLowercase(bytes[offset + i]) != Attributes.asciiLowercase(suffix[i]) {
                return false
            }
            i &+= 1
        }
        return true
    }

    @inline(__always)
    static func hasSuffixLowercaseAscii(_ bytes: [UInt8], _ lowerSuffix: [UInt8]) -> Bool {
        if lowerSuffix.count > bytes.count { return false }
        let offset = bytes.count - lowerSuffix.count
        var i = 0
        while i < lowerSuffix.count {
            if Attributes.asciiLowercase(bytes[offset + i]) != lowerSuffix[i] {
                return false
            }
            i &+= 1
        }
        return true
    }

    @inline(__always)
    static func hasSuffixLowercaseAscii(_ bytes: ByteSlice, _ lowerSuffix: [UInt8]) -> Bool {
        if lowerSuffix.count > bytes.count { return false }
        let offset = bytes.count - lowerSuffix.count
        var i = 0
        while i < lowerSuffix.count {
            if Attributes.asciiLowercase(bytes[offset + i]) != lowerSuffix[i] {
                return false
            }
            i &+= 1
        }
        return true
    }

    private static func containsLowercaseAsciiKMP(
        _ haystack: UnsafeBufferPointer<UInt8>,
        _ lowerNeedle: [UInt8]
    ) -> Bool {
        let needleCount = lowerNeedle.count
        var lps = [Int](repeating: 0, count: needleCount)
        var len = 0
        var i = 1
        while i < needleCount {
            if lowerNeedle[i] == lowerNeedle[len] {
                len &+= 1
                lps[i] = len
                i &+= 1
            } else if len != 0 {
                len = lps[len - 1]
            } else {
                i &+= 1
            }
        }
        let hayCount = haystack.count
        var h = 0
        var n = 0
        while h < hayCount {
            if Attributes.asciiLowercase(haystack[h]) == lowerNeedle[n] {
                h &+= 1
                n &+= 1
                if n == needleCount {
                    return true
                }
            } else if n != 0 {
                n = lps[n - 1]
            } else {
                h &+= 1
            }
        }
        return false
    }

    @inline(__always)
    static func containsIgnoreCaseAscii(_ bytes: [UInt8], _ needle: [UInt8]) -> Bool {
        let hayCount = bytes.count
        let needleCount = needle.count
        if needleCount == 0 { return true }
        if needleCount > hayCount { return false }
        if needleCount > 8 {
            var lowerNeedle = [UInt8](repeating: 0, count: needleCount)
            for idx in 0..<needleCount {
                lowerNeedle[idx] = Attributes.asciiLowercase(needle[idx])
            }
            return bytes.withUnsafeBufferPointer { containsLowercaseAsciiKMP($0, lowerNeedle) }
        }
        let limit = hayCount - needleCount
        var i = 0
        while i <= limit {
            var j = 0
            while j < needleCount {
                if Attributes.asciiLowercase(bytes[i + j]) != Attributes.asciiLowercase(needle[j]) {
                    break
                }
                j &+= 1
            }
            if j == needleCount {
                return true
            }
            i &+= 1
        }
        return false
    }

    @inline(__always)
    static func containsIgnoreCaseAscii(_ bytes: ByteSlice, _ needle: [UInt8]) -> Bool {
        let hayCount = bytes.count
        let needleCount = needle.count
        if needleCount == 0 { return true }
        if needleCount > hayCount { return false }
        if needleCount > 8 {
            var lowerNeedle = [UInt8](repeating: 0, count: needleCount)
            for idx in 0..<needleCount {
                lowerNeedle[idx] = Attributes.asciiLowercase(needle[idx])
            }
            return bytes.withUnsafeBytes { containsLowercaseAsciiKMP($0, lowerNeedle) }
        }
        let limit = hayCount - needleCount
        var i = 0
        while i <= limit {
            var j = 0
            while j < needleCount {
                if Attributes.asciiLowercase(bytes[i + j]) != Attributes.asciiLowercase(needle[j]) {
                    break
                }
                j &+= 1
            }
            if j == needleCount {
                return true
            }
            i &+= 1
        }
        return false
    }

    @inline(__always)
    static func equalsIgnoreCase(_ lhs: [UInt8], _ rhs: ByteSlice) -> Bool {
        if lhs.count != rhs.count { return false }
        var i = 0
        for b in rhs {
            if Attributes.asciiLowercase(b) != Attributes.asciiLowercase(lhs[i]) {
                return false
            }
            i &+= 1
        }
        return true
    }

    @inline(__always)
    static func containsLowercaseAscii(_ bytes: [UInt8], _ lowerNeedle: [UInt8]) -> Bool {
        let hayCount = bytes.count
        let needleCount = lowerNeedle.count
        if needleCount == 0 { return true }
        if needleCount > hayCount { return false }
        if needleCount > 8 {
            return bytes.withUnsafeBufferPointer { containsLowercaseAsciiKMP($0, lowerNeedle) }
        }
        let limit = hayCount - needleCount
        var i = 0
        while i <= limit {
            var j = 0
            while j < needleCount {
                if Attributes.asciiLowercase(bytes[i + j]) != lowerNeedle[j] {
                    break
                }
                j &+= 1
            }
            if j == needleCount {
                return true
            }
            i &+= 1
        }
        return false
    }

    @inline(__always)
    static func containsLowercaseAscii(_ bytes: ByteSlice, _ lowerNeedle: [UInt8]) -> Bool {
        let hayCount = bytes.count
        let needleCount = lowerNeedle.count
        if needleCount == 0 { return true }
        if needleCount > hayCount { return false }
        if needleCount > 8 {
            return bytes.withUnsafeBytes { containsLowercaseAsciiKMP($0, lowerNeedle) }
        }
        let limit = hayCount - needleCount
        var i = 0
        while i <= limit {
            var j = 0
            while j < needleCount {
                if Attributes.asciiLowercase(bytes[i + j]) != lowerNeedle[j] {
                    break
                }
                j &+= 1
            }
            if j == needleCount {
                return true
            }
            i &+= 1
        }
        return false
    }
    enum StringError: Error {
        case empty
        case short
        case error(String)
    }

    // memoised padding up to 10
    fileprivate static let padding: [String] = ["", " ", "  ", "   ", "    ", "     ", "      ", "       ", "        ", "         ", "          "]
    private static let empty = ""
    private static let space = " "

    public static let spaceUTF8: [UInt8] = " ".utf8Array
    public static let backslashTUTF8: [UInt8] = "\t".utf8Array
    public static let backslashNUTF8: [UInt8] = "\n".utf8Array
    public static let backslashFUTF8: [UInt8] = "\u{000C}".utf8Array
    public static let backslashRUTF8: [UInt8] = "\r".utf8Array
    public static let backshashRBackslashNUTF8: [UInt8] = "\r\n".utf8Array
    @usableFromInline
    static let utf8NBSPLead: UInt8 = 0xC2
    @usableFromInline
    static let utf8NBSPTrail: UInt8 = 0xA0
    @usableFromInline
    static let utf8Lead3Min: UInt8 = 0xE0
    @usableFromInline
    static let utf8Lead4Min: UInt8 = 0xF0
    @usableFromInline
    static func isAsciiWhitespaceByte(_ byte: UInt8) -> Bool {
        return byte == TokeniserStateVars.spaceByte ||
            byte == TokeniserStateVars.tabByte ||
            byte == TokeniserStateVars.newLineByte ||
            byte == TokeniserStateVars.formFeedByte ||
            byte == TokeniserStateVars.carriageReturnByte
    }

    
    /**
     * Join a collection of strings by a seperator
     * - parameter strings: collection of string objects
     * - parameter sep: string to place between strings
     * - returns: joined string
     */
    public static func join(_ strings: [String], sep: String) -> String {
        return strings.joined(separator: sep)
    }
    public static func join(_ strings: Set<String>, sep: String) -> String {
        return strings.joined(separator: sep)
    }

    public static func join(_ strings: OrderedSet<String>, sep: String) -> String {
		return strings.joined(separator: sep)
	}

//    /**
//     * Join a collection of strings by a seperator
//     * - parameter strings: iterator of string objects
//     * - parameter sep: string to place between strings
//     * - returns: joined string
//     */
//    public static String join(Iterator strings, String sep) {
//    if (!strings.hasNext())
//    return ""
//    
//    String start = strings.next().toString()
//    if (!strings.hasNext()) // only one, avoid builder
//    return start
//    
//    StringBuilder sb = new StringBuilder(64).append(start)
//    while (strings.hasNext()) {
//    sb.append(sep)
//    sb.append(strings.next())
//    }
//    return sb.toString()
//    }
    /**
     * Returns space padding
     * - parameter width: amount of padding desired
     * - returns: string of spaces * width
     */
    public static func padding(_ width: Int) -> String {

        if width <= 0 {
            return empty
        }

        if width < padding.count {
            return padding[width]
        }
        
        return String.init(repeating: space, count: width)
    }

    /**
     * Tests if a string is blank: emtpy, or only whitespace (" ", \r\n, \t, etc)
     * - parameter string: string to test
     * - returns: if string is blank
     */
    public static func isBlank(_ string: String) -> Bool {
        return isBlankTextBytes(string.utf8)
    }

    // CharacterExt's whitespace set consists only of these ASCII scalars
    // (including the CRLF Character). Any other byte makes the text nonblank,
    // including malformed UTF-8, which String(decoding:) would replace.
    @inline(__always)
    static func isBlankTextBytes<Bytes: Collection>(_ bytes: Bytes) -> Bool where Bytes.Element == UInt8 {
        for byte in bytes {
            switch byte {
            case 0x09, 0x0A, 0x0C, 0x0D, 0x20: continue
            default: return false
            }
        }
        return true
    }

    /**
     * Tests if a string is numeric, i.e. contains only digit characters
     * - parameter string: string to test
     * - returns: true if only digit chars, false if empty or contains non-digit chrs
     */
    public static func isNumeric(_ string: String) -> Bool {
        if (string.isEmpty) {
            return false
        }

        for chr in string {
            if !("0"..."9" ~= chr) {
                return false
            }
        }
        return true
    }

    /**
     * Tests if a code point is "whitespace" as defined in the HTML spec.
     * - parameter c: code point to test
     * - returns: true if code point is whitespace, false otherwise
     */
    public static func isWhitespace(_ c: Character) -> Bool {
        //(c == " " || c == UnicodeScalar.BackslashT || c == "\n" || (c == "\f" ) || c == "\r")
        return c.isWhitespace
    }

    /**
     * Tests if a code point is "whitespace" as defined in the HTML spec.
     * - parameter bytes: code point to test
     * - returns: true if code point is whitespace, false otherwise
     */
    @inlinable
    public static func isWhitespace(_ bytes: [UInt8]) -> Bool {
        return bytes == Self.spaceUTF8 ||
        bytes == Self.backslashTUTF8 ||
        bytes == Self.backslashNUTF8 ||
        bytes == Self.backslashFUTF8 ||
        bytes == Self.backslashRUTF8 ||
        bytes == Self.backshashRBackslashNUTF8
    }
    
    /**
     * Normalise the whitespace within this string; multiple spaces collapse to a single, and all whitespace characters
     * (e.g. newline, tab) convert to a simple space
     * - parameter string: content to normalise
     * - returns: normalised string
     */
    public static func normaliseWhitespace(_ string: String) -> String {
        let sb: StringBuilder  = StringBuilder.init()
        appendNormalisedWhitespace(sb, string: string, stripLeading: false)
        return sb.toString()
    }
    
    /**
     * Normalise the whitespace within this string; multiple spaces collapse to a single, and all whitespace characters
     * (e.g. newline, tab) convert to a simple space
     * - parameter string: content to normalise
     * - returns: normalised string
     */
    public static func normaliseWhitespace(_ string: [UInt8]) -> String {
        if !needsWhitespaceNormalization(string) {
            return String(decoding: string, as: UTF8.self)
        }
        let sb: StringBuilder = StringBuilder(string.count)
        appendNormalisedWhitespace(sb, string: string, stripLeading: false)
        return sb.toString()
    }

    public static func normaliseWhitespace(_ string: ArraySlice<UInt8>) -> String {
        if !needsWhitespaceNormalization(string) {
            return String(decoding: string, as: UTF8.self)
        }
        let sb: StringBuilder = StringBuilder(string.count)
        appendNormalisedWhitespace(sb, string: string, stripLeading: false)
        return sb.toString()
    }

    static func normaliseWhitespace(_ string: ByteSlice) -> String {
        if !needsWhitespaceNormalization(string) {
            return string.withUnsafeBytes { buf in
                return String(decoding: buf, as: UTF8.self)
            }
        }
        let sb: StringBuilder = StringBuilder(string.count)
        appendNormalisedWhitespace(sb, string: string, stripLeading: false)
        return sb.toString()
    }

    /**
     * After normalizing the whitespace within a string, appends it to a string builder.
     * - parameter accum: builder to append to
     * - parameter string: string to normalize whitespace within
     * - parameter stripLeading: set to true if you wish to remove any leading whitespace
     */
    public static func appendNormalisedWhitespace(_ accum: StringBuilder, string: String, stripLeading: Bool) {
        var lastWasWhite: Bool = false
        var reachedNonWhite: Bool  = false

        for c in string {
            if (isWhitespace(c)) {
                if ((stripLeading && !reachedNonWhite) || lastWasWhite) {
                    continue
                }
                accum.append(TokeniserStateVars.spaceByte)
                lastWasWhite = true
            } else {
                accum.append(c)
                lastWasWhite = false
                reachedNonWhite = true
            }
        }
    }

    /**
     * After normalizing the whitespace within a string, appends it to a string builder.
     * - parameter accum: builder to append to
     * - parameter string: string to normalize whitespace within
     * - parameter stripLeading: set to true if you wish to remove any leading whitespace
     */
    public static func appendNormalisedWhitespace(_ accum: StringBuilder, string: [UInt8], stripLeading: Bool) {
        var lastWasWhite = false
        var reachedNonWhite = false
        var i = 0
        while i < string.count {
            let firstByte = string[i]
            if firstByte < TokeniserStateVars.asciiUpperLimitByte {
                if isAsciiWhitespaceByte(firstByte) {
                    if (stripLeading && !reachedNonWhite) || lastWasWhite {
                        i += 1
                        continue
                    }
                    accum.append(TokeniserStateVars.spaceByte)
                    lastWasWhite = true
                } else {
                    accum.append(firstByte)
                    lastWasWhite = false
                    reachedNonWhite = true
                }
                i += 1
                continue
            }
            if firstByte == utf8NBSPLead, i + 1 < string.count, string[i + 1] == utf8NBSPTrail {
                if (stripLeading && !reachedNonWhite) || lastWasWhite {
                    i += 2
                    continue
                }
                accum.append(TokeniserStateVars.spaceByte)
                lastWasWhite = true
                i += 2
                continue
            }
            // Non-ASCII scalar, append as-is.
            let scalarByteCount: Int
            if firstByte < utf8Lead3Min {
                scalarByteCount = 2
            } else if firstByte < utf8Lead4Min {
                scalarByteCount = 3
            } else {
                scalarByteCount = 4
            }
            let end = i + scalarByteCount
            guard end <= string.count else { break }
            accum.append(string[i..<end])
            lastWasWhite = false
            reachedNonWhite = true
            i = end
        }
    }

    @inline(__always)
    private static func needsWhitespaceNormalization(_ string: [UInt8]) -> Bool {
        var lastWasWhitespace = false
        var i = 0
        while i < string.count {
            let byte = string[i]
            if byte == TokeniserStateVars.spaceByte ||
                byte == TokeniserStateVars.tabByte ||
                byte == TokeniserStateVars.newLineByte ||
                byte == TokeniserStateVars.formFeedByte ||
                byte == TokeniserStateVars.carriageReturnByte {
                if byte != TokeniserStateVars.spaceByte || lastWasWhitespace {
                    return true
                }
                lastWasWhitespace = true
            } else {
                lastWasWhitespace = false
            }
            i &+= 1
        }
        return false
    }

    @inline(__always)
    private static func needsWhitespaceNormalization(_ string: ArraySlice<UInt8>) -> Bool {
        var lastWasWhitespace = false
        var i = string.startIndex
        let end = string.endIndex
        while i < end {
            let byte = string[i]
            if byte == TokeniserStateVars.spaceByte ||
                byte == TokeniserStateVars.tabByte ||
                byte == TokeniserStateVars.newLineByte ||
                byte == TokeniserStateVars.formFeedByte ||
                byte == TokeniserStateVars.carriageReturnByte {
                if byte != TokeniserStateVars.spaceByte || lastWasWhitespace {
                    return true
                }
                lastWasWhitespace = true
            } else {
                lastWasWhitespace = false
            }
            i = string.index(after: i)
        }
        return false
    }

    @inline(__always)
    private static func needsWhitespaceNormalization(_ string: ByteSlice) -> Bool {
        var lastWasWhitespace = false
        var i = 0
        let count = string.count
        while i < count {
            let byte = string[i]
            if byte == TokeniserStateVars.spaceByte ||
                byte == TokeniserStateVars.tabByte ||
                byte == TokeniserStateVars.newLineByte ||
                byte == TokeniserStateVars.formFeedByte ||
                byte == TokeniserStateVars.carriageReturnByte {
                if byte != TokeniserStateVars.spaceByte || lastWasWhitespace {
                    return true
                }
                lastWasWhitespace = true
            } else {
                lastWasWhitespace = false
            }
            i &+= 1
        }
        return false
    }

    

    @inlinable
    public static func appendNormalisedWhitespace(_ accum: StringBuilder, string: ArraySlice<UInt8>, stripLeading: Bool) {
        if !string.isEmpty {
            var skipProbe = false
            let count = string.count
            if count <= 64 {
                var hasWhitespace = false
                var asciiOnly = true
                for b in string {
                    if b >= TokeniserStateVars.asciiUpperLimitByte {
                        asciiOnly = false
                        break
                    }
                    if isAsciiWhitespaceByte(b) {
                        hasWhitespace = true
                        break
                    }
                }
                if asciiOnly && !hasWhitespace {
                    accum.append(string)
                    return
                }
                if asciiOnly && hasWhitespace {
                    skipProbe = true
                }
            }
            #if canImport(Darwin) || canImport(Glibc)
            if !skipProbe {
                let hasWhitespace = string.withUnsafeBytes { buf -> Bool in
                    guard let basePtr = buf.bindMemory(to: UInt8.self).baseAddress else {
                        return false
                    }
                    return memchr(basePtr, Int32(TokeniserStateVars.spaceByte), count) != nil ||
                        memchr(basePtr, Int32(TokeniserStateVars.tabByte), count) != nil ||
                        memchr(basePtr, Int32(TokeniserStateVars.newLineByte), count) != nil ||
                        memchr(basePtr, Int32(TokeniserStateVars.formFeedByte), count) != nil ||
                        memchr(basePtr, Int32(TokeniserStateVars.carriageReturnByte), count) != nil ||
                        memchr(basePtr, Int32(utf8NBSPTrail), count) != nil ||
                        memchr(basePtr, Int32(utf8NBSPLead), count) != nil
                }
                if !hasWhitespace {
                    accum.append(string)
                    return
                }
            }
            #else
            var hasWhitespace = false
            for b in string {
                if b == TokeniserStateVars.spaceByte ||
                    (b >= TokeniserStateVars.tabByte && b <= TokeniserStateVars.carriageReturnByte) {
                    hasWhitespace = true
                    break
                }
            }
            if !hasWhitespace {
                accum.append(string)
                return
            }
            #endif
        }
        var lastWasWhite = false
        var reachedNonWhite = false
        string.withUnsafeBytes { buf in
            guard let basePtr = buf.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = buf.count
            var i = 0
            while i < count {
                let firstByte = basePtr[i]
                if firstByte < TokeniserStateVars.asciiUpperLimitByte {
                    if isAsciiWhitespaceByte(firstByte) {
                        if (stripLeading && !reachedNonWhite) || lastWasWhite {
                            i &+= 1
                            continue
                        }
                        accum.append(TokeniserStateVars.spaceByte)
                        lastWasWhite = true
                        i &+= 1
                        continue
                    }
                    var j = i &+ 1
                    while j < count {
                        let b = basePtr[j]
                        if b >= TokeniserStateVars.asciiUpperLimitByte || isAsciiWhitespaceByte(b) {
                            break
                        }
                        j &+= 1
                    }
                    accum.write(contentsOf: basePtr.advanced(by: i), count: j - i)
                    lastWasWhite = false
                    reachedNonWhite = true
                    i = j
                    continue
                }
                if firstByte == utf8NBSPLead {
                    let next = i &+ 1
                    if next < count, basePtr[next] == utf8NBSPTrail {
                        if (stripLeading && !reachedNonWhite) || lastWasWhite {
                            i = next &+ 1
                            continue
                        }
                        accum.append(TokeniserStateVars.spaceByte)
                        lastWasWhite = true
                        i = next &+ 1
                        continue
                    }
                }
                let scalarByteCount: Int
                if firstByte < utf8Lead3Min {
                    scalarByteCount = 2
                } else if firstByte < utf8Lead4Min {
                    scalarByteCount = 3
                } else {
                    scalarByteCount = 4
                }
                let next = i &+ scalarByteCount
                if next > count { return }
                accum.write(contentsOf: basePtr.advanced(by: i), count: scalarByteCount)
                lastWasWhite = false
                reachedNonWhite = true
                i = next
            }
        }
    }

    @inline(__always)
    static func appendNormalisedWhitespace(_ accum: StringBuilder,
                                                  string: ByteSlice,
                                                  stripLeading: Bool) {
        if string.isEmpty { return }
        var lastWasWhite = false
        var sawWhitespace = false
        string.withUnsafeBytes { buf in
            guard let basePtr = buf.baseAddress else { return }
            appendNormalisedWhitespaceBytes(
                accum,
                basePtr: basePtr,
                count: buf.count,
                stripLeading: stripLeading,
                lastWasWhite: &lastWasWhite,
                sawWhitespace: &sawWhitespace
            )
        }
    }

    @inlinable
    public static func appendNormalisedWhitespace(_ accum: StringBuilder,
                                                  string: ArraySlice<UInt8>,
                                                  stripLeading: Bool,
                                                  lastWasWhite: inout Bool) {
        var sawWhitespace = false
        appendNormalisedWhitespace(
            accum,
            string: string,
            stripLeading: stripLeading,
            lastWasWhite: &lastWasWhite,
            sawWhitespace: &sawWhitespace
        )
    }

    @inline(__always)
    static func appendNormalisedWhitespace(_ accum: StringBuilder,
                                                  string: ByteSlice,
                                                  stripLeading: Bool,
                                                  lastWasWhite: inout Bool) {
        var sawWhitespace = false
        if string.isEmpty { return }
        string.withUnsafeBytes { buf in
            guard let basePtr = buf.baseAddress else { return }
            appendNormalisedWhitespaceBytes(
                accum,
                basePtr: basePtr,
                count: buf.count,
                stripLeading: stripLeading,
                lastWasWhite: &lastWasWhite,
                sawWhitespace: &sawWhitespace
            )
        }
    }

    @inlinable
    public static func appendNormalisedWhitespace(_ accum: StringBuilder,
                                                  string: ArraySlice<UInt8>,
                                                  stripLeading: Bool,
                                                  lastWasWhite: inout Bool,
                                                  sawWhitespace: inout Bool) {
        if !string.isEmpty {
            // Fast path for ASCII slices that only contain single spaces (no tabs/newlines/NBSP, no doubles).
            var previousWasSpace = false
            var sawSpace = false
            var asciiOnlySingleSpace = true
            var i = string.startIndex
            let end = string.endIndex
            while i < end {
                let b = string[i]
                if b >= TokeniserStateVars.asciiUpperLimitByte {
                    asciiOnlySingleSpace = false
                    break
                }
                if b == TokeniserStateVars.spaceByte {
                    sawSpace = true
                    if previousWasSpace {
                        asciiOnlySingleSpace = false
                        break
                    }
                    previousWasSpace = true
                } else if b == TokeniserStateVars.tabByte ||
                            b == TokeniserStateVars.newLineByte ||
                            b == TokeniserStateVars.formFeedByte ||
                            b == TokeniserStateVars.carriageReturnByte {
                    asciiOnlySingleSpace = false
                    break
                } else {
                    previousWasSpace = false
                }
                i = string.index(after: i)
            }
            if asciiOnlySingleSpace {
                var start = string.startIndex
                if (stripLeading || lastWasWhite) && string[start] == TokeniserStateVars.spaceByte {
                    start = string.index(after: start)
                    if start == end {
                        return
                    }
                }
                accum.append(string[start..<end])
                if let last = string.last {
                    lastWasWhite = (last == TokeniserStateVars.spaceByte)
                }
                if sawSpace {
                    sawWhitespace = true
                }
                return
            }
        }
        if !string.isEmpty {
            var skipProbe = false
            let count = string.count
            if count <= 64 {
                var hasWhitespace = false
                var asciiOnly = true
                for b in string {
                    if b >= TokeniserStateVars.asciiUpperLimitByte {
                        asciiOnly = false
                        break
                    }
                    if isAsciiWhitespaceByte(b) {
                        hasWhitespace = true
                        break
                    }
                }
                if asciiOnly && !hasWhitespace {
                    accum.append(string)
                    if let last = string.last {
                        lastWasWhite = (last == TokeniserStateVars.spaceByte)
                    }
                    return
                }
                if asciiOnly && hasWhitespace {
                    skipProbe = true
                }
            }
            #if canImport(Darwin) || canImport(Glibc)
            if !skipProbe {
                let hasWhitespace = string.withUnsafeBytes { buf -> Bool in
                    guard let basePtr = buf.bindMemory(to: UInt8.self).baseAddress else {
                        return false
                    }
                    return memchr(basePtr, Int32(TokeniserStateVars.spaceByte), count) != nil ||
                        memchr(basePtr, Int32(TokeniserStateVars.tabByte), count) != nil ||
                        memchr(basePtr, Int32(TokeniserStateVars.newLineByte), count) != nil ||
                        memchr(basePtr, Int32(TokeniserStateVars.formFeedByte), count) != nil ||
                        memchr(basePtr, Int32(TokeniserStateVars.carriageReturnByte), count) != nil ||
                        memchr(basePtr, Int32(utf8NBSPTrail), count) != nil ||
                        memchr(basePtr, Int32(utf8NBSPLead), count) != nil
                }
                if !hasWhitespace {
                    accum.append(string)
                    if let last = string.last {
                        lastWasWhite = (last == TokeniserStateVars.spaceByte)
                    }
                    return
                }
            }
            #else
            var hasWhitespace = false
            for b in string {
                if b == TokeniserStateVars.spaceByte ||
                    (b >= TokeniserStateVars.tabByte && b <= TokeniserStateVars.carriageReturnByte) {
                    hasWhitespace = true
                    break
                }
            }
            if !hasWhitespace {
                accum.append(string)
                if let last = string.last {
                    lastWasWhite = (last == TokeniserStateVars.spaceByte)
                }
                return
            }
            #endif
        }
        var reachedNonWhite = false
        string.withUnsafeBytes { buf in
            guard let basePtr = buf.bindMemory(to: UInt8.self).baseAddress else { return }
            let count = buf.count
            var i = 0
            while i < count {
                let firstByte = basePtr[i]
                if firstByte < TokeniserStateVars.asciiUpperLimitByte {
                    if isAsciiWhitespaceByte(firstByte) {
                        if (stripLeading && !reachedNonWhite) || lastWasWhite {
                            i &+= 1
                            continue
                        }
                        accum.append(TokeniserStateVars.spaceByte)
                        lastWasWhite = true
                        sawWhitespace = true
                        i &+= 1
                        continue
                    }
                    var j = i &+ 1
                    while j < count {
                        let b = basePtr[j]
                        if b >= TokeniserStateVars.asciiUpperLimitByte || isAsciiWhitespaceByte(b) {
                            break
                        }
                        j &+= 1
                    }
                    accum.write(contentsOf: basePtr.advanced(by: i), count: j - i)
                    lastWasWhite = false
                    reachedNonWhite = true
                    i = j
                    continue
                }
                if firstByte == utf8NBSPLead {
                    let next = i &+ 1
                    if next < count, basePtr[next] == utf8NBSPTrail {
                        if (stripLeading && !reachedNonWhite) || lastWasWhite {
                            i = next &+ 1
                            continue
                        }
                        accum.append(TokeniserStateVars.spaceByte)
                        lastWasWhite = true
                        sawWhitespace = true
                        i = next &+ 1
                        continue
                    }
                }
                let scalarByteCount: Int
                if firstByte < utf8Lead3Min {
                    scalarByteCount = 2
                } else if firstByte < utf8Lead4Min {
                    scalarByteCount = 3
                } else {
                    scalarByteCount = 4
                }
                let next = i &+ scalarByteCount
                if next > count { return }
                accum.write(contentsOf: basePtr.advanced(by: i), count: scalarByteCount)
                lastWasWhite = false
                reachedNonWhite = true
                i = next
            }
        }
    }

    @inline(__always)
    static func appendNormalisedWhitespace(_ accum: StringBuilder,
                                                  string: ByteSlice,
                                                  stripLeading: Bool,
                                                  lastWasWhite: inout Bool,
                                                  sawWhitespace: inout Bool) {
        if string.isEmpty { return }
        string.withUnsafeBytes { buf in
            guard let basePtr = buf.baseAddress else { return }
            appendNormalisedWhitespaceBytes(
                accum,
                basePtr: basePtr,
                count: buf.count,
                stripLeading: stripLeading,
                lastWasWhite: &lastWasWhite,
                sawWhitespace: &sawWhitespace
            )
        }
    }

    @inline(__always)
    private static func appendNormalisedWhitespaceBytes(_ accum: StringBuilder,
                                                       basePtr: UnsafePointer<UInt8>,
                                                       count: Int,
                                                       stripLeading: Bool,
                                                       lastWasWhite: inout Bool,
                                                       sawWhitespace: inout Bool) {
        if count <= 0 { return }
        // Fast path for ASCII slices that only contain single spaces (no tabs/newlines/NBSP, no doubles).
        var previousWasSpace = false
        var sawSpace = false
        var asciiOnlySingleSpace = true
        var i = 0
        while i < count {
            let b = basePtr[i]
            if b >= TokeniserStateVars.asciiUpperLimitByte {
                asciiOnlySingleSpace = false
                break
            }
            if b == TokeniserStateVars.spaceByte {
                sawSpace = true
                if previousWasSpace {
                    asciiOnlySingleSpace = false
                    break
                }
                previousWasSpace = true
            } else if b == TokeniserStateVars.tabByte ||
                        b == TokeniserStateVars.newLineByte ||
                        b == TokeniserStateVars.formFeedByte ||
                        b == TokeniserStateVars.carriageReturnByte {
                asciiOnlySingleSpace = false
                break
            } else {
                previousWasSpace = false
            }
            i &+= 1
        }
        if asciiOnlySingleSpace {
            var start = 0
            if (stripLeading || lastWasWhite) && basePtr[0] == TokeniserStateVars.spaceByte {
                start = 1
                if start >= count {
                    return
                }
            }
            accum.write(contentsOf: basePtr.advanced(by: start), count: count - start)
            lastWasWhite = (basePtr[count - 1] == TokeniserStateVars.spaceByte)
            if sawSpace {
                sawWhitespace = true
            }
            return
        }
        var skipProbe = false
        if count <= 64 {
            var hasWhitespace = false
            var asciiOnly = true
            var j = 0
            while j < count {
                let b = basePtr[j]
                if b >= TokeniserStateVars.asciiUpperLimitByte {
                    asciiOnly = false
                    break
                }
                if isAsciiWhitespaceByte(b) {
                    hasWhitespace = true
                    break
                }
                j &+= 1
            }
            if asciiOnly && !hasWhitespace {
                accum.write(contentsOf: basePtr, count: count)
                lastWasWhite = false
                return
            }
            if asciiOnly && hasWhitespace {
                skipProbe = true
            }
        }
        #if canImport(Darwin) || canImport(Glibc)
        if !skipProbe {
            let hasWhitespace = memchr(basePtr, Int32(TokeniserStateVars.spaceByte), count) != nil ||
                memchr(basePtr, Int32(TokeniserStateVars.tabByte), count) != nil ||
                memchr(basePtr, Int32(TokeniserStateVars.newLineByte), count) != nil ||
                memchr(basePtr, Int32(TokeniserStateVars.formFeedByte), count) != nil ||
                memchr(basePtr, Int32(TokeniserStateVars.carriageReturnByte), count) != nil ||
                memchr(basePtr, Int32(utf8NBSPTrail), count) != nil ||
                memchr(basePtr, Int32(utf8NBSPLead), count) != nil
            if !hasWhitespace {
                accum.write(contentsOf: basePtr, count: count)
                lastWasWhite = false
                return
            }
        }
        #else
        var hasWhitespace = false
        var k = 0
        while k < count {
            let b = basePtr[k]
            if b == TokeniserStateVars.spaceByte ||
                (b >= TokeniserStateVars.tabByte && b <= TokeniserStateVars.carriageReturnByte) {
                hasWhitespace = true
                break
            }
            k &+= 1
        }
        if !hasWhitespace {
            accum.write(contentsOf: basePtr, count: count)
            lastWasWhite = false
            return
        }
        #endif

        var reachedNonWhite = false
        var idx = 0
        while idx < count {
            let firstByte = basePtr[idx]
            if firstByte < TokeniserStateVars.asciiUpperLimitByte {
                if isAsciiWhitespaceByte(firstByte) {
                    if (stripLeading && !reachedNonWhite) || lastWasWhite {
                        idx &+= 1
                        continue
                    }
                    accum.append(TokeniserStateVars.spaceByte)
                    lastWasWhite = true
                    sawWhitespace = true
                    idx &+= 1
                    continue
                }
                var j = idx &+ 1
                while j < count {
                    let b = basePtr[j]
                    if b >= TokeniserStateVars.asciiUpperLimitByte || isAsciiWhitespaceByte(b) {
                        break
                    }
                    j &+= 1
                }
                accum.write(contentsOf: basePtr.advanced(by: idx), count: j - idx)
                lastWasWhite = false
                reachedNonWhite = true
                idx = j
                continue
            }
            if firstByte == utf8NBSPLead {
                let next = idx &+ 1
                if next < count, basePtr[next] == utf8NBSPTrail {
                    if (stripLeading && !reachedNonWhite) || lastWasWhite {
                        idx = next &+ 1
                        continue
                    }
                    accum.append(TokeniserStateVars.spaceByte)
                    lastWasWhite = true
                    sawWhitespace = true
                    idx = next &+ 1
                    continue
                }
            }
            let scalarByteCount: Int
            if firstByte < utf8Lead3Min {
                scalarByteCount = 2
            } else if firstByte < utf8Lead4Min {
                scalarByteCount = 3
            } else {
                scalarByteCount = 4
            }
            let next = idx &+ scalarByteCount
            if next > count { return }
            // Batch adjacent non-ASCII sequences that need no whitespace rewrite.
            // Preserve the existing lead-byte stepping and truncated-tail behavior.
            var runEnd = next
            while runEnd < count {
                let lead = basePtr[runEnd]
                if lead < TokeniserStateVars.asciiUpperLimitByte { break }
                if lead == utf8NBSPLead && runEnd + 1 < count && basePtr[runEnd + 1] == utf8NBSPTrail { break }
                let width = lead < utf8Lead3Min ? 2 : (lead < utf8Lead4Min ? 3 : 4)
                if width > count - runEnd { break }
                runEnd += width
            }
            accum.write(contentsOf: basePtr.advanced(by: idx), count: runEnd - idx)
            lastWasWhite = false
            reachedNonWhite = true
            idx = runEnd
        }
    }


//    open static func inSorted(_ needle: String, haystack: [String]) -> Bool {
//        return binarySearch(haystack, searchItem: needle) >= 0
//    }
//
//    open static func binarySearch<T: Comparable>(_ inputArr: Array<T>, searchItem: T) -> Int {
//        var lowerIndex = 0
//        var upperIndex = inputArr.count - 1
//
//        while (true) {
//            let currentIndex = (lowerIndex + upperIndex)/2
//            if(inputArr[currentIndex] == searchItem) {
//                return currentIndex
//            } else if (lowerIndex > upperIndex) {
//                return -1
//            } else {
//                if (inputArr[currentIndex] > searchItem) {
//                    upperIndex = currentIndex - 1
//                } else {
//                    lowerIndex = currentIndex + 1
//                }
//            }
//        }
//    }

    /**
     * Create a new absolute URL, from a provided existing absolute URL and a relative URL component.
     * - parameter base: the existing absolulte base URL
     * - parameter relUrl: the relative URL to resolve. (If it's already absolute, it will be returned)
     * - returns: the resolved absolute URL
     */
    //NOTE: Not sure it work
    public static func resolve(_ base: URL, relUrl: String) -> URL? {
        var base = base
        if (base.pathComponents.isEmpty && base.absoluteString.last != "/" && !base.isFileURL) {
            base = base.appendingPathComponent("/", isDirectory: false)
        }
        return URL(string: escapingComponents(in: relUrl), relativeTo: base)
    }

    /**
     * Create a new absolute URL, from a provided existing absolute URL and a relative URL component.
     * - parameter baseUrl: the existing absolute base URL
     * - parameter relUrl: the relative URL to resolve. (If it's already absolute, it will be returned)
     * - returns: an absolute URL if one was able to be generated, or the empty string if not
     */
    public static func resolve(_ baseUrl: String, relUrl: String ) -> String {
        let base = URL(string: escapingComponents(in: baseUrl))
        
        if base == nil || base?.scheme == nil {
            let abs = urlFromString(relUrl)
            return abs != nil && abs?.scheme != nil ? abs!.absoluteURL.absoluteString : empty
        } else {
            if let url = resolve(base!, relUrl: relUrl) {
                return url.absoluteURL.absoluteString
            }
            
            // Preserve empty references without letting a failed nonempty URL
            // inherit the base URL's trusted scheme.
            if relUrl.isEmpty {
                return base!.absoluteString
            }
            return empty
        }
    }
    
    // The URL Standard ignores C0 controls and spaces around a URL, and tabs
    // and newlines anywhere in it. Foundation escapes them or rejects the URL.
    // Not part of resolve(_:relUrl:): the cleaner has its own whitespace modes.
    static func strippingIgnoredURLCharacters(_ input: String) -> String {
        let bytes = input.utf8
        guard bytes.contains(where: { $0 <= 0x20 }) else { return input }
        guard let first = bytes.firstIndex(where: { $0 > 0x20 }),
              let last = bytes.lastIndex(where: { $0 > 0x20 }) else { return "" }
        return String(decoding: bytes[first...last].filter { $0 != 0x09 && $0 != 0x0A && $0 != 0x0D }, as: UTF8.self)
    }

    // Foundation may escape every '%' in a path, query or fragment that also
    // contains an unescaped character (see #268). Escape those characters here
    // and keep the escapes that are there: decoding first would turn %26 into '&'.
    private static func escapingComponents(in input: String) -> String {
        let bytes = input.utf8
        let fragment = bytes.firstIndex(of: UInt8(ascii: "#")) ?? bytes.endIndex
        let query = bytes[..<fragment].firstIndex(of: UInt8(ascii: "?")) ?? fragment
        guard query != fragment || bytes.contains(UInt8(ascii: "%")) else { return input }

        let (path, hasScheme) = pathStart(in: bytes[..<query])
        let firstSegmentEnd: String.Index
        if !hasScheme && path < query && bytes[path] != UInt8(ascii: "/") {
            firstSegmentEnd = bytes[path..<query].firstIndex(of: UInt8(ascii: "/")) ?? query
        } else {
            firstSegmentEnd = path
        }
        var output: [UInt8] = []
        var copied = bytes.startIndex
        let hex: [UInt8] = [
            0x30, 0x31, 0x32, 0x33, 0x34, 0x35, 0x36, 0x37,
            0x38, 0x39, 0x41, 0x42, 0x43, 0x44, 0x45, 0x46
        ]

        @inline(__always)
        func isHex(_ byte: UInt8) -> Bool {
            (48...57).contains(byte) || (65...70).contains(byte) || (97...102).contains(byte)
        }

        @inline(__always)
        func isEscape(at index: String.Index, end: String.Index) -> Bool {
            let next = bytes.index(after: index)
            guard next < end, isHex(bytes[next]) else { return false }
            let last = bytes.index(after: next)
            return last < end && isHex(bytes[last])
        }

        func escapeComponent(
            _ range: Range<String.Index>,
            requireExistingEscape: Bool,
            isAllowed: (UInt8, String.Index) -> Bool
        ) {
            var hasExistingEscape = false
            var needsEscape = false
            var i = range.lowerBound
            while i < range.upperBound {
                let byte = bytes[i]
                if byte == UInt8(ascii: "%") {
                    if isEscape(at: i, end: range.upperBound) {
                        hasExistingEscape = true
                        i = bytes.index(i, offsetBy: 3)
                        continue
                    }
                    needsEscape = true
                } else if !isAllowed(byte, i) {
                    needsEscape = true
                }
                i = bytes.index(after: i)
                if needsEscape && (!requireExistingEscape || hasExistingEscape) {
                    break
                }
            }
            guard needsEscape, !requireExistingEscape || hasExistingEscape else { return }

            var spanStart = copied
            i = range.lowerBound
            while i < range.upperBound {
                let byte = bytes[i]
                let next = bytes.index(after: i)
                if byte == UInt8(ascii: "%"), isEscape(at: i, end: range.upperBound) {
                    i = bytes.index(i, offsetBy: 3)
                    continue
                }
                if byte == UInt8(ascii: "%") || !isAllowed(byte, i) {
                    if output.isEmpty {
                        output.reserveCapacity(bytes.count + 16)
                    }
                    output.append(contentsOf: bytes[spanStart..<i])
                    output.append(UInt8(ascii: "%"))
                    output.append(hex[Int(byte >> 4)])
                    output.append(hex[Int(byte & 15)])
                    spanStart = next
                    copied = next
                }
                i = next
            }
        }

        escapeComponent(path..<query, requireExistingEscape: true) { byte, index in
            isPathByte(byte) && (byte != UInt8(ascii: ":") || index >= firstSegmentEnd)
        }
        if query < fragment {
            escapeComponent(bytes.index(after: query)..<fragment, requireExistingEscape: false) { byte, _ in
                isQueryOrFragmentByte(byte)
            }
        }
        if fragment < bytes.endIndex {
            escapeComponent(bytes.index(after: fragment)..<bytes.endIndex, requireExistingEscape: true) { byte, _ in
                isQueryOrFragmentByte(byte)
            }
        }
        guard !output.isEmpty else { return input }
        output.append(contentsOf: bytes[copied...])
        return String(decoding: output, as: UTF8.self)
    }

    // The path follows a valid RFC 3986 scheme and authority, which may contain
    // characters that must not be escaped, such as the brackets of an IPv6 host.
    private static func pathStart(in bytes: Substring.UTF8View) -> (index: String.Index, hasScheme: Bool) {
        var start = bytes.startIndex
        var hasScheme = false
        if let delimiter = bytes.firstIndex(where: { $0 == UInt8(ascii: ":") || $0 == UInt8(ascii: "/") }),
           bytes[delimiter] == UInt8(ascii: ":"),
           isScheme(bytes[..<delimiter]) {
            start = bytes.index(after: delimiter)
            hasScheme = true
        }
        guard bytes[start...].starts(with: "//".utf8) else { return (start, hasScheme) }
        return (bytes[bytes.index(start, offsetBy: 2)...].firstIndex(of: UInt8(ascii: "/")) ?? bytes.endIndex, hasScheme)
    }

    private static func isScheme(_ bytes: Substring.UTF8View) -> Bool {
        guard let first = bytes.first,
              (65...90).contains(first) || (97...122).contains(first) else {
            return false
        }
        for byte in bytes.dropFirst() {
            let valid = (48...57).contains(byte) || (65...90).contains(byte) || (97...122).contains(byte)
                || byte == UInt8(ascii: "+") || byte == UInt8(ascii: "-") || byte == UInt8(ascii: ".")
            if !valid {
                return false
            }
        }
        return true
    }

    private static func isPathByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 48...57, 65...90, 97...122,
             UInt8(ascii: "-"), UInt8(ascii: "."), UInt8(ascii: "_"), UInt8(ascii: "~"),
             UInt8(ascii: "!"), UInt8(ascii: "$"), UInt8(ascii: "&"), UInt8(ascii: "'"),
             UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "*"), UInt8(ascii: "+"),
             UInt8(ascii: ","), UInt8(ascii: ";"), UInt8(ascii: "="), UInt8(ascii: ":"),
             UInt8(ascii: "@"), UInt8(ascii: "/"):
            return true
        default:
            return false
        }
    }

    private static func isQueryOrFragmentByte(_ byte: UInt8) -> Bool {
        byte == UInt8(ascii: "?") || isPathByte(byte)
    }

    private static func urlFromString(_ input: String) -> URL? {
        let escaped = escapingComponents(in: input)
#if os(macOS) || os(iOS) || os(tvOS) || os(watchOS)
        return CFURLCreateWithString(nil, escaped as CFString, nil) as URL?
#else
        return URL(string: escaped)
#endif
    }
}
