//
//  String.swift
//  SwifSoup
//
//  Created by Nabil Chatbi on 21/04/16.
//

import Foundation

extension UInt8 {
    /// Checks if the byte represents a whitespace character:
    /// Space, Tab, Newline, Carriage Return, Form Feed, or Vertical Tab.
    @usableFromInline
    @inline(__always)
    var isWhitespace: Bool {
        switch self {
        case TokeniserStateVars.spaceByte, // Space
            TokeniserStateVars.tabByte, // Tab (\t)
            TokeniserStateVars.newLineByte, // Newline (\n)
            TokeniserStateVars.carriageReturnByte, // Carriage Return (\r)
            TokeniserStateVars.formFeedByte, // Form Feed (\f)
            TokeniserStateVars.verticalTabByte: // Vertical Tab (\v)
            return true
        default:
            return false
        }
    }
}

extension ArraySlice where Element == UInt8 {
    @inline(__always)
    public func lowercased() -> ArraySlice<UInt8> {
        // Check if any element needs lowercasing
        guard self.contains(where: { $0 >= 65 && $0 <= 90 }) else { return self }
        // Avoid mutating the underlying slice storage.
        var out: [UInt8] = []
        out.reserveCapacity(self.count)
        for b in self {
            if b >= 65 && b <= 90 {
                out.append(b + 32)
            } else {
                out.append(b)
            }
        }
        return ArraySlice(out)
    }
    
    public func trim() -> ArraySlice<UInt8> {
        // Helper function to check if a byte is whitespace
        func isWhitespace(_ byte: UInt8) -> Bool {
            return byte == TokeniserStateVars.spaceByte ||
                (byte >= TokeniserStateVars.tabByte && byte <= TokeniserStateVars.carriageReturnByte)
        }
        
        var start = startIndex
        var end = endIndex
        var trimmed = false
        
        while start < end, isWhitespace(self[start]) {
            formIndex(after: &start)
            trimmed = true
        }
        
        while start < end, isWhitespace(self[index(before: end)]) {
            formIndex(before: &end)
            trimmed = true
        }
        
        return trimmed ? self[start..<end] : self
    }
}

#if hasAttribute(retroactive)
extension Array: @retroactive Comparable where Element == UInt8 {}
#else
extension Array: Comparable where Element == UInt8 {}
#endif
extension Array where Element == UInt8 {
    @inline(__always)
    public func lowercased() -> [UInt8] {
        // Check if any element needs lowercasing
        guard self.contains(where: { $0 >= 65 && $0 <= 90 }) else { return self }
        // Only allocate a new array if necessary
        var result = self
        for i in result.indices {
            let b = result[i]
            if b >= 65 && b <= 90 {
                result[i] = b + 32
            }
        }
        return result
    }

    @inline(__always)
    func uppercased() -> [UInt8] {
        map { $0 >= 97 && $0 <= 122 ? $0 - 32 : $0 }
    }
     
    @inline(__always)
    func unicodeScalars() -> [UnicodeScalar] {
        var scalars: [UnicodeScalar] = []
        var decoder = UTF8()
        var iterator = makeIterator()
        
        while true {
            switch decoder.decode(&iterator) {
            case .scalarValue(let scalar):
                scalars.append(scalar)
            case .emptyInput:
                return scalars
            case .error:
                // Skip invalid byte
                _ = iterator.next()
            }
        }
    }
    
    @inline(__always)
    public func hasPrefix(_ prefix: [UInt8]) -> Bool {
        guard self.count >= prefix.count else { return false }
        return zip(self, prefix).allSatisfy { $0 == $1 }
    }
    
    public static func < (lhs: [UInt8], rhs: [UInt8]) -> Bool {
        for (byte1, byte2) in zip(lhs, rhs) {
            if byte1 < byte2 {
                return true
            } else if byte1 > byte2 {
                return false
            }
        }
        return lhs.count < rhs.count
    }
    
    @inline(__always)
    func equals(_ string: String) -> Bool {
        return self == string.utf8Array
    }
    
    @inline(__always)
    func equals(_ string: [UInt8]) -> Bool {
        return self == string
    }
    
    @inline(__always)
    public func trim() -> [UInt8] {
        // Helper function to check if a byte is whitespace
        func isWhitespace(_ byte: UInt8) -> Bool {
            return byte == TokeniserStateVars.spaceByte ||
                (byte >= TokeniserStateVars.tabByte && byte <= TokeniserStateVars.carriageReturnByte)
        }
        
        var start = startIndex
        var end = endIndex
        var trimmed = false
        
        while start < end, isWhitespace(self[start]) {
            formIndex(after: &start)
            trimmed = true
        }
        
        while start < end, isWhitespace(self[index(before: end)]) {
            formIndex(before: &end)
            trimmed = true
        }
        
        return trimmed ? Array(self[start..<end]) : self
    }
    
    @inline(__always)
    func substring(_ beginPrefix: Int) -> [UInt8] {
        return Array(self.dropFirst(beginPrefix))
    }
    
    @inline(__always)
    func equalsIgnoreCase(string: [UInt8]?) -> Bool {
        guard let string else { return false }
        guard self.count == string.count else { return false }
        
        for (byte1, byte2) in zip(self.lazy, string.lazy) {
            // Convert ASCII uppercase to lowercase by adding 32
            let lowerByte1 = (byte1 >= 65 && byte1 <= 90) ? byte1 + 32 : byte1
            let lowerByte2 = (byte2 >= 65 && byte2 <= 90) ? byte2 + 32 : byte2
            if lowerByte1 != lowerByte2 {
                return false
            }
        }
        return true
    }
    
    @usableFromInline
    @inline(__always)
    func caseInsensitiveCompare<T: Collection>(_ other: T) -> ComparisonResult where T.Element == UInt8 {
//    func caseInsensitiveCompare(_ other: [UInt8]) -> ComparisonResult {
        for (byte1, byte2) in zip(self.lazy, other.lazy) {
            let lower1 = (byte1 >= 65 && byte1 <= 90) ? byte1 + 32 : byte1
            let lower2 = (byte2 >= 65 && byte2 <= 90) ? byte2 + 32 : byte2
            if lower1 < lower2 { return .orderedAscending }
            if lower1 > lower2 { return .orderedDescending }
        }
        return self.count < other.count ? .orderedAscending : (self.count > other.count ? .orderedDescending : .orderedSame)
    }
}

#if hasAttribute(retroactive)
extension ArraySlice: @retroactive Comparable where Element == UInt8 {}
#else
extension ArraySlice: Comparable where Element == UInt8 {}
#endif
extension ArraySlice where Element == UInt8 {
    public static func < (lhs: ArraySlice<UInt8>, rhs: ArraySlice<UInt8>) -> Bool {
//    public static func < (lhs: [UInt8], rhs: [UInt8]) -> Bool {
        for (byte1, byte2) in zip(lhs, rhs) {
            if byte1 < byte2 {
                return true
            } else if byte1 > byte2 {
                return false
            }
        }
        return lhs.count < rhs.count
    }
    
    @inline(__always)
    func equals(_ string: String) -> Bool {
        return self == string.utf8Array[...]
    }
    
    @inline(__always)
    func equals(_ string: ArraySlice<UInt8>) -> Bool {
        return self == string
    }

    @inline(__always)
    func toInt(radix: Int) -> Int? {
        if let string = String(bytes: self, encoding: .utf8) {
            return Int(string, radix: radix)
        }
        return nil
    }

    @inline(__always)
    public func toIntAscii(radix: Int) -> Int? {
        guard radix >= 2 && radix <= 36 else { return nil }
        var value = 0
        for b in self {
            let digit: Int
            if b >= 48 && b <= 57 {
                digit = Int(b - 48)
            } else if b >= 65 && b <= 90 {
                digit = Int(b - 55)
            } else if b >= 97 && b <= 122 {
                digit = Int(b - 87)
            } else {
                return nil
            }
            if digit >= radix { return nil }
            if value > (Int.max - digit) / radix {
                return nil
            }
            value = value * radix + digit
        }
        return value
    }
}

extension String {

    @inline(__always)
    public var utf8Array: [UInt8] {
        if let out = self.utf8.withContiguousStorageIfAvailable({ buffer -> [UInt8] in
            let count = buffer.count
            if count == 0 { return [] }
            guard let srcBase = buffer.baseAddress else {
                return Array(self.utf8)
            }
            var out = [UInt8](repeating: 0, count: count)
            out.withUnsafeMutableBytes { dst in
                if let dstBase = dst.baseAddress {
                    dstBase.copyMemory(from: srcBase, byteCount: count)
                }
            }
            return out
        }) {
            return out
        }
        return Array(self.utf8)
    }
    
    @inline(__always)
    public var utf8ArraySlice: ArraySlice<UInt8> {
        return ArraySlice(self.utf8Array)
    }

    @inline(__always)
    func equals(_ string: [UInt8]?) -> Bool {
        return self.utf8Array == string
    }
    
    @inline(__always)
	subscript (i: Int) -> Character {
        return self[self.index(self.startIndex, offsetBy: i)]
    }

    @inline(__always)
	subscript (i: Int) -> String {
        return String(self[i] as Character)
    }

    init<S: Sequence>(_ ucs: S)where S.Iterator.Element == UnicodeScalar {
        var s = ""
        s.unicodeScalars.append(contentsOf: ucs)
        self = s
    }

    @inline(__always)
	func unicodeScalar(_ i: Int) -> UnicodeScalar {
        let ix = unicodeScalars.index(unicodeScalars.startIndex, offsetBy: i)
		return unicodeScalars[ix]
    }

    @inline(__always)
	func string(_ offset: Int, _ count: Int) -> String {
		let truncStart = self.unicodeScalars.count-offset
		return String(self.unicodeScalars.suffix(truncStart).prefix(count))
	}

    static func split(_ value: String, _ offset: Int, _ count: Int) -> String {
        let start = value.index(value.startIndex, offsetBy: offset)
        let end = value.index(value.startIndex, offsetBy: count+offset)
        #if swift(>=4)
        return String(value[start..<end])
        #else
        let range = start..<end
        return value.substring(with: range)
        #endif
    }

    @inline(__always)
    func isEmptyOrWhitespace() -> Bool {
        if(self.isEmpty) {
            return true
        }
        return (self.trimmingCharacters(in: CharacterSet.whitespaces) == "")
    }

    @inline(__always)
	func startsWith(_ string: String) -> Bool {
        return self.hasPrefix(string)
    }
    
    func indexOf(_ substring: String, _ offset: Int) -> Int {
        guard offset >= 0,
              let start = index(startIndex, offsetBy: offset, limitedBy: endIndex) else {
            return -1
        }
        if substring.isEmpty {
            return offset
        }
        let needleChars = Array(substring)
        let needleCount = needleChars.count
        if needleCount <= 8 {
            guard var upper = index(start, offsetBy: needleCount, limitedBy: endIndex) else {
                return -1
            }
            var lower = start
            var position = offset
            while true {
                if self[lower..<upper] == substring { return position }
                guard upper < endIndex else { return -1 }
                formIndex(after: &lower)
                formIndex(after: &upper)
                position += 1
            }
        }
        // Linear-time KMP over Character preserves Swift Character equality
        // (canonical equivalence and grapheme boundaries) without O(H * M) blowup.
        var lps = [Int](repeating: 0, count: needleCount)
        var len = 0
        var i = 1
        while i < needleCount {
            if needleChars[i] == needleChars[len] {
                len &+= 1
                lps[i] = len
                i &+= 1
            } else if len != 0 {
                len = lps[len - 1]
            } else {
                i &+= 1
            }
        }
        var hIndex = start
        var hPos = offset
        var n = 0
        while hIndex < endIndex {
            let ch = self[hIndex]
            while n > 0 && ch != needleChars[n] {
                n = lps[n - 1]
            }
            if ch == needleChars[n] {
                n &+= 1
                if n == needleCount {
                    return hPos - needleCount + 1
                }
            }
            formIndex(after: &hIndex)
            hPos &+= 1
        }
        return -1
    }

    @inline(__always)
	func indexOf(_ substring: String) -> Int {
        return self.indexOf(substring, 0)
    }

    @inline(__always)
    public func trim() -> String {
        // trimmingCharacters() in the stdlib is not very efficiently
        // implemented, perhaps because it always creates a new string.
        // Avoid actually calling it if it's not needed.
        guard !isEmpty else { return self }
        return trimAsciiWhitespaceFast()
    }

    @inline(__always)
    private func trimAsciiWhitespaceFast() -> String {
        guard !isEmpty else { return self }
        let (firstChar, lastChar) = (first!, last!)
        if firstChar.isWhitespace || lastChar.isWhitespace || firstChar == "\n" || lastChar == "\n" {
            let utf8View = self.utf8
            var start = utf8View.startIndex
            var end = utf8View.endIndex

            while start < end {
                let byte = utf8View[start]
                if byte >= 128 {
                    return trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !byte.isWhitespace {
                    break
                }
                start = utf8View.index(after: start)
            }

            while start < end {
                let prev = utf8View.index(before: end)
                let byte = utf8View[prev]
                if byte >= 128 {
                    return trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !byte.isWhitespace {
                    break
                }
                end = prev
            }

            if start == utf8View.startIndex && end == utf8View.endIndex {
                return self
            }
            return String(decoding: utf8View[start..<end], as: UTF8.self)
        }
        return self
    }

    @inline(__always)
    func equalsIgnoreCase(string: String?) -> Bool {
        if let string {
            return caseInsensitiveCompare(string) == .orderedSame
        }
        return false
    }

    @usableFromInline
    @inline(__always)
    static func toHexString(n: Int) -> String {
        return String(format: "%2x", n)
    }

    @inline(__always)
    func insert(string: String, ind: Int) -> String {
        return  String(self.prefix(ind)) + string + String(self.suffix(self.count-ind))
    }

    @inline(__always)
    func charAt(_ i: Int) -> Character {
        return self[i] as Character
    }

    @inline(__always)
    func utf8ByteAt(_ i: Int) -> UInt8 {
      return self.utf8Array[i]
    }

    @inline(__always)
	func substring(_ beginIndex: Int) -> String {
        return String.split(self, beginIndex, self.count-beginIndex)
    }

    @inline(__always)
	func substring(_ beginIndex: Int, _ count: Int) -> String {
        return String.split(self, beginIndex, count)
    }

    func regionMatches(
        ignoreCase: Bool,
        selfOffset: Int,
        other: String,
        otherOffset: Int,
        targetLength: Int
    ) -> Bool {
        guard selfOffset >= 0, otherOffset >= 0, targetLength >= 0,
              var lhs = index(startIndex, offsetBy: selfOffset, limitedBy: endIndex),
              var rhs = other.index(other.startIndex, offsetBy: otherOffset, limitedBy: other.endIndex) else {
            return false
        }
        // Keep Character equality and per-Character case folding. Advance each
        // cursor once instead of reconstructing it from the start per comparison.
        for _ in 0..<targetLength {
            guard lhs != endIndex, rhs != other.endIndex else { return false }
            let charSelf = self[lhs]
            let charOther = other[rhs]
            if ignoreCase {
                if charSelf.lowercase != charOther.lowercase { return false }
            } else if charSelf != charOther {
                return false
            }
            formIndex(after: &lhs)
            other.formIndex(after: &rhs)
        }
        return true
    }

    @inline(__always)
    func startsWith(_ input: String, _ offset: Int) -> Bool {
        guard offset >= 0,
              var cursor = index(startIndex, offsetBy: offset, limitedBy: endIndex) else {
            return false
        }
        for expected in input {
            guard cursor != endIndex, self[cursor] == expected else { return false }
            formIndex(after: &cursor)
        }
        return true
    }

    @inline(__always)
    func replaceFirst(of pattern: String, with replacement: String) -> String {
        if let range = self.range(of: pattern) {
            return self.replacingCharacters(in: range, with: replacement)
        } else {
            return self
        }
    }

    func replaceAll(of pattern: String, with replacement: String, options: NSRegularExpression.Options = []) -> String {
        do {
            let regex = try NSRegularExpression(pattern: pattern, options: [])
            let range = NSRange(0..<self.utf16.count)
            return regex.stringByReplacingMatches(in: self, options: [],
                                                  range: range, withTemplate: replacement)
        } catch {
            return self
        }
    }

    @inline(__always)
    func equals(_ s: String?) -> Bool {
		if(s == nil) {return false}
        return self == s!
    }
}

extension String.Encoding {
    func canEncode(_ c: UnicodeScalar) -> Bool {
        switch self {
        case .ascii:
            return c.value < UInt32(TokeniserStateVars.asciiUpperLimitByte)
        case .utf8:
            return c.value <= UInt32(TokeniserStateVars.unicodeMaxScalar)
            //return true // real is:!(Character.isLowSurrogate(c) || Character.isHighSurrogate(c)) - but already check above (?)
        case .utf16:
            return c.value <= UInt32(TokeniserStateVars.unicodeMaxScalar)
        default:
            return String(Character(c)).cString(using: self) != nil
        }
	}

    public func displayName() -> String {
        switch self {
            case String.Encoding.ascii: return "US-ASCII"
            case String.Encoding.nextstep: return "nextstep"
            case String.Encoding.japaneseEUC: return "EUC-JP"
            case String.Encoding.utf8: return "UTF-8"
            case String.Encoding.isoLatin1: return "csISOLatin1"
            case String.Encoding.symbol: return "MacSymbol"
            case String.Encoding.nonLossyASCII: return "nonLossyASCII"
            case String.Encoding.shiftJIS: return "shiftJIS"
            case String.Encoding.isoLatin2: return "csISOLatin2"
            case String.Encoding.unicode: return "unicode"
            case String.Encoding.windowsCP1251: return "windows-1251"
            case String.Encoding.windowsCP1252: return "windows-1252"
            case String.Encoding.windowsCP1253: return "windows-1253"
            case String.Encoding.windowsCP1254: return "windows-1254"
            case String.Encoding.windowsCP1250: return "windows-1250"
            case String.Encoding.iso2022JP: return "iso2022jp"
            case String.Encoding.macOSRoman: return "macOSRoman"
            case String.Encoding.utf16: return "UTF-16"
            case String.Encoding.utf16BigEndian: return "UTF-16BE"
            case String.Encoding.utf16LittleEndian: return "UTF-16LE"
            case String.Encoding.utf32: return "UTF-32"
            case String.Encoding.utf32BigEndian: return "UTF-32BE"
            case String.Encoding.utf32LittleEndian: return "UTF-32LE"
        default:
            return self.description
        }
    }

    /// Errors that are thrown when a `String.Encoding` fails to be represented as a MIME type.
    public enum EncodingMIMETypeError: Error, LocalizedError {
        /// There is no IANA equivalent of the provided string encoding.
        case noIANAEquivalent(String.Encoding)

        /// Returns a human-readable representation of this error.
        public var errorDescription: String? {
            switch self {
            case .noIANAEquivalent(let encoding):
                return String("There is no IANA equivalent for \(encoding)")
            }
        }
    }

    /// Returns the encoding as an equivalent IANA MIME name.
    ///
    /// - SeeAlso: https://www.iana.org/assignments/character-sets/character-sets.xhtml
    /// - Throws: EncodingMIMETypeError if there is no IANA-compatible MIME name.
    public func mimeName() throws -> String {
        switch self {
            case .ascii: return "US-ASCII"
            case .nextstep: throw EncodingMIMETypeError.noIANAEquivalent(self)
            case .japaneseEUC: return "EUC-JP"
            case .utf8: return "UTF-8"
            case .isoLatin1: return "csISOLatin1"
            case .symbol: throw EncodingMIMETypeError.noIANAEquivalent(self)
            case .nonLossyASCII: return "US-ASCII"
            case .shiftJIS: return "Shift_JIS"
            case .isoLatin2: return "csISOLatin2"
            case .windowsCP1251: return "windows-1251"
            case .windowsCP1252: return "windows-1252"
            case .windowsCP1253: return "windows-1253"
            case .windowsCP1254: return "windows-1254"
            case .windowsCP1250: return "windows-1250"
            case .iso2022JP: return "csISO2022JP"
            case .macOSRoman: throw EncodingMIMETypeError.noIANAEquivalent(self)
            case .utf16: return "UTF-16"
            case .utf16BigEndian: return "UTF-16BE"
            case .utf16LittleEndian: return "UTF-16LE"
            case .utf32: return "UTF-32"
            case .utf32BigEndian: return "UTF-32BE"
            case .utf32LittleEndian: return "UTF-32LE"
            default: throw EncodingMIMETypeError.noIANAEquivalent(self)
        }
    }
}
