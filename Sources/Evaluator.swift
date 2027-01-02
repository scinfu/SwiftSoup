//
//  Evaluator.swift
//  SwiftSoup
//
//  Created by Nabil Chatbi on 22/10/16.
//

import Foundation

/// Evaluates that an element matches the selector.
open class Evaluator: @unchecked Sendable {
    public init () {}

    /**
     Test if the element meets the evaluator's requirements.
     
     - parameter root:    Root of the matching subtree
     - parameter element: tested element
     - returns: Returns `true` if the requirements are met or `false` otherwise.
     */
    open func matches(_ root: Element, _ element: Element)throws->Bool {
        preconditionFailure("self method must be overridden")
    }

    internal func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
        return try matches(root, element)
    }

    internal var containsMutableOr: Bool {
        return false
    }

    open func toString() -> String {
        preconditionFailure("self method must be overridden")
    }

    // Indexed plans may skip candidates and reorder predicates. Only known
    // built-ins can opt into that behavior: open/custom evaluators may depend on
    // call order, mutate the DOM, or hide custom evaluators inside wrappers.
    // Recompute through the graph because CombiningEvaluator.Or is mutable.
    internal var supportsIndexedCandidateFiltering: Bool {
        let dynamicType = type(of: self)
        if let combined = self as? CombiningEvaluator,
           dynamicType == CombiningEvaluator.And.self || dynamicType == CombiningEvaluator.Or.self {
            return combined.evaluators.allSatisfy { $0.supportsIndexedCandidateFiltering }
        }
        if let structural = self as? StructuralEvaluator,
           dynamicType == StructuralEvaluator.Has.self ||
           dynamicType == StructuralEvaluator.Not.self ||
           dynamicType == StructuralEvaluator.Parent.self ||
           dynamicType == StructuralEvaluator.ImmediateParent.self ||
           dynamicType == StructuralEvaluator.PreviousSibling.self ||
           dynamicType == StructuralEvaluator.ImmediatePreviousSibling.self {
            return structural.evaluator.supportsIndexedCandidateFiltering
        }
        return dynamicType == StructuralEvaluator.Root.self ||
            dynamicType == Evaluator.Tag.self ||
            dynamicType == Evaluator.TagEndsWith.self ||
            dynamicType == Evaluator.Id.self ||
            dynamicType == Evaluator.Class.self ||
            dynamicType == Evaluator.Attribute.self ||
            dynamicType == Evaluator.AttributeStarting.self ||
            dynamicType == Evaluator.AttributeWithValue.self ||
            dynamicType == Evaluator.AttributeWithValueNot.self ||
            dynamicType == Evaluator.AttributeWithValueStarting.self ||
            dynamicType == Evaluator.AttributeWithValueEnding.self ||
            dynamicType == Evaluator.AttributeWithValueContaining.self ||
            dynamicType == Evaluator.AttributeWithValueMatching.self ||
            dynamicType == Evaluator.AllElements.self ||
            dynamicType == Evaluator.IndexLessThan.self ||
            dynamicType == Evaluator.IndexGreaterThan.self ||
            dynamicType == Evaluator.IndexEquals.self ||
            dynamicType == Evaluator.IsLastChild.self ||
            dynamicType == Evaluator.IsFirstOfType.self ||
            dynamicType == Evaluator.IsLastOfType.self ||
            dynamicType == Evaluator.IsNthChild.self ||
            dynamicType == Evaluator.IsNthLastChild.self ||
            dynamicType == Evaluator.IsNthOfType.self ||
            dynamicType == Evaluator.IsNthLastOfType.self ||
            dynamicType == Evaluator.IsFirstChild.self ||
            dynamicType == Evaluator.IsRoot.self ||
            dynamicType == Evaluator.IsOnlyChild.self ||
            dynamicType == Evaluator.IsOnlyOfType.self ||
            dynamicType == Evaluator.IsEmpty.self ||
            dynamicType == Evaluator.ContainsText.self ||
            dynamicType == Evaluator.ContainsOwnText.self ||
            dynamicType == Evaluator.ContainsData.self ||
            dynamicType == Evaluator.Matches.self ||
            dynamicType == Evaluator.MatchesOwn.self
    }

    /**
     * Evaluator for tag name
     */
    public class Tag: Evaluator, @unchecked Sendable {
        private let tagName: [UInt8]
        public let tagNameNormal: [UInt8]
        private let tagId: Token.Tag.TagId

        public init(_ tagName: String) {
            let utf8TagName = tagName.utf8Array
            self.tagName = utf8TagName
            self.tagNameNormal = utf8TagName.lowercased()
            self.tagId = Token.Tag.tagIdForBytes(self.tagNameNormal) ?? .none
        }
        
        public init(_ tagName: [UInt8]) {
            self.tagName = tagName
            self.tagNameNormal = tagName.lowercased()
            self.tagId = Token.Tag.tagIdForBytes(self.tagNameNormal) ?? .none
        }

        open override func matches(_ root: Element, _ element: Element) throws -> Bool {
            if tagId != .none {
                let elTagId = element._tag.tagId
                if elTagId != .none {
                    return elTagId == tagId
                }
            }
            return element.tagNameNormalUTF8() == tagNameNormal
        }

        open override func toString() -> String {
            return String(decoding: tagName, as: UTF8.self)
        }
    }

    /**
     * Evaluator for tag name that ends with the given suffix. ASCII case insensitive.
     */
    public final class TagEndsWith: Evaluator, @unchecked Sendable {
        private let tagName: String
        private let tagNameNormal: [UInt8]

        public init(_ tagName: String) {
            self.tagName = tagName
            self.tagNameNormal = tagName.utf8Array.lowercased()
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            return element.tagNameNormalUTF8().suffix(tagNameNormal.count).elementsEqual(tagNameNormal)
        }

        public override func toString() -> String {
            return String(tagName)
        }
    }

    /**
     * Evaluator for element id
     */
    public final class Id: Evaluator, @unchecked Sendable {
        @usableFromInline
        let id: String
        @usableFromInline
        let idBytes: [UInt8]

        public init(_ id: String) {
            self.id = id
            self.idBytes = id.utf8Array
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            if SelectorEvalContext.isBuiltInElement(element) {
                guard let attributes = element.attributes else {
                    return idBytes.isEmpty
                }
                let slice = try attributes.getIgnoreCaseSlice(key: Element.idString)
                return slice.count == idBytes.count && slice.elementsEqual(idBytes)
            }
            return idBytes == element.idUTF8()
        }

        public override func toString() -> String {
            return "#\(id)"
        }

    }

    /**
     * Evaluator for element class
     */
    public final class Class: Evaluator, @unchecked Sendable {
        @usableFromInline
        let className: String
        @usableFromInline
        let classNameBytes: [UInt8]

        public init(_ className: String) {
            self.className = className
            self.classNameBytes = className.utf8Array
        }

        public override func matches(_ root: Element, _ element: Element) -> Bool {
            return element.hasClass(classNameBytes)
        }

        public override func toString() -> String {
            return ".\(className)"
        }

    }

    /**
     * Evaluator for attribute name matching
     */
    public final class Attribute: Evaluator, @unchecked Sendable {
        @usableFromInline
        let key: String
        @usableFromInline
        let keyBytes: [UInt8]

        public init(_ key: String) {
            self.key = key
            self.keyBytes = key.trim().lowercased().utf8Array
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            return element.hasAttr(keyBytes)
        }

        public override func toString() -> String {
            return "[\(key)]"
        }

    }

    /**
     * Evaluator for attribute name prefix matching
     */
    public final class AttributeStarting: Evaluator, @unchecked Sendable {
        private let keyPrefix: [UInt8]

        public init(_ keyPrefix: [UInt8]) throws {
            try Validate.notEmpty(string: keyPrefix)
            self.keyPrefix = keyPrefix.lowercased()
        }

        public override func matches(_ root: Element, _ element: Element) throws -> Bool {
            if let values = element.getAttributes() {
                for attribute in values {
                    let key = attribute.keySlice
                    if key.count < keyPrefix.count { continue }
                    var matches = true
                    var i = 0
                    while i < keyPrefix.count {
                        let b = key[i]
                        let lower = (b >= 65 && b <= 90) ? (b &+ 32) : b
                        if lower != keyPrefix[i] {
                            matches = false
                            break
                        }
                        i &+= 1
                    }
                    if matches {
                        return true
                    }
                }
            }
            return false
        }

        public override func toString() -> String {
            return "[^\(String(decoding: keyPrefix, as: UTF8.self))]"
        }

    }

    /**
     * Evaluator for attribute name/value matching
     */
    public final class AttributeWithValue: AttributeKeyPair, @unchecked Sendable {
        public override init(_ key: String, _ value: String)throws {
            try super.init(key, value)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            return try matchesValue(of: element)
        }

        public override func toString() -> String {
            return "[\(key)=\(value)]"
        }

    }

    /**
     * Evaluator for attribute name != value matching
     */
    public final class AttributeWithValueNot: AttributeKeyPair, @unchecked Sendable {
        public override init(_ key: String, _ value: String)throws {
            try super.init(key, value)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            return try !matchesValue(of: element)
        }

        public override func toString() -> String {
            return "[\(key)!=\(value)]"
        }

    }

    /**
     Evaluator for the CSS `|=` attribute selector (exact value or value followed by a hyphen).
     */
    public final class AttributeWithValueDashMatch: AttributeKeyPair, @unchecked Sendable {
        public override init(_ key: String, _ value: String) throws {
            try super.init(key, value)
        }

        public override func matches(_ root: Element, _ element: Element) throws -> Bool {
            if let slice = element.attrSlice(keyBytes) {
                return dashMatches(slice)
            }
            if !Element.isAbsAttributeKey(keyBytes) {
                return false
            }
            let bytes = try element.attr(keyBytes)
            guard !bytes.isEmpty else { return false }
            return dashMatches(bytes)
        }

        @inline(__always)
        private func dashMatches(_ candidate: ByteSlice) -> Bool {
            if StringUtil.isAscii(candidate), StringUtil.isAscii(valueBytes) {
                if candidate.count == valueBytes.count {
                    return StringUtil.hasPrefixLowercaseAscii(candidate, valueBytes)
                }
                guard candidate.count > valueBytes.count,
                      candidate[valueBytes.count] == 0x2D else { return false }
                return StringUtil.hasPrefixLowercaseAscii(candidate, valueBytes)
            }
            let lower = candidate.withUnsafeBytes { String(decoding: $0, as: UTF8.self) }.lowercased()
            return dashMatchesLowercased(lower)
        }

        @inline(__always)
        private func dashMatches(_ candidate: [UInt8]) -> Bool {
            if StringUtil.isAscii(candidate), StringUtil.isAscii(valueBytes) {
                if candidate.count == valueBytes.count {
                    return StringUtil.hasPrefixLowercaseAscii(candidate, valueBytes)
                }
                guard candidate.count > valueBytes.count,
                      candidate[valueBytes.count] == 0x2D else { return false }
                return StringUtil.hasPrefixLowercaseAscii(candidate, valueBytes)
            }
            return dashMatchesLowercased(String(decoding: candidate, as: UTF8.self).lowercased())
        }

        @inline(__always)
        private func dashMatchesLowercased(_ lower: String) -> Bool {
            if lower == value {
                return true
            }
            guard lower.hasPrefix(value) else { return false }
            let nextIndex = lower.index(lower.startIndex, offsetBy: value.count)
            return nextIndex < lower.endIndex && lower[nextIndex] == "-"
        }

        public override func toString() -> String {
            return "[\(key)|=\(value)]"
        }
    }

    /**
     * Evaluator for attribute name/value matching (value prefix)
     */
    public final class AttributeWithValueStarting: AttributeKeyPair, @unchecked Sendable {
        public override init(_ key: String, _ value: String)throws {
            try super.init(key, value)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            // CSS substring selectors with an empty operand match nothing.
            guard !valueBytes.isEmpty else { return false }
            if let slice = element.attrSlice(keyBytes) {
                if slice.isEmpty { return false }
                if StringUtil.isAscii(slice),
                   StringUtil.isAscii(valueBytes) {
                    return StringUtil.hasPrefixLowercaseAscii(slice, valueBytes)
                }
                let string = slice.withUnsafeBytes { String(decoding: $0, as: UTF8.self) }
                return string.lowercased().hasPrefix(value)
            }
            if !Element.isAbsAttributeKey(keyBytes) {
                return false
            }
            let bytes = try element.attr(keyBytes)
            if bytes.isEmpty { return false }
            if StringUtil.isAscii(bytes),
               StringUtil.isAscii(valueBytes) {
                return StringUtil.hasPrefixLowercaseAscii(bytes, valueBytes)
            }
            return String(decoding: bytes, as: UTF8.self).lowercased().hasPrefix(value)
        }

        public override func toString() -> String {
            return "[\(key)^=\(value)]"
        }

    }

    /**
     * Evaluator for attribute name/value matching (value ending)
     */
    public final class AttributeWithValueEnding: AttributeKeyPair, @unchecked Sendable {
        public override init(_ key: String, _ value: String)throws {
            try super.init(key, value)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            // CSS substring selectors with an empty operand match nothing.
            guard !valueBytes.isEmpty else { return false }
            if let slice = element.attrSlice(keyBytes) {
                if slice.isEmpty { return false }
                if StringUtil.isAscii(slice),
                   StringUtil.isAscii(valueBytes) {
                    return StringUtil.hasSuffixLowercaseAscii(slice, valueBytes)
                }
                let string = slice.withUnsafeBytes { String(decoding: $0, as: UTF8.self) }
                return string.lowercased().hasSuffix(value)
            }
            if !Element.isAbsAttributeKey(keyBytes) {
                return false
            }
            let bytes = try element.attr(keyBytes)
            if bytes.isEmpty { return false }
            if StringUtil.isAscii(bytes),
               StringUtil.isAscii(valueBytes) {
                return StringUtil.hasSuffixLowercaseAscii(bytes, valueBytes)
            }
            return String(decoding: bytes, as: UTF8.self).lowercased().hasSuffix(value)
        }

        public override func toString() -> String {
            return "[\(key)$=\(value)]"
        }

    }

    /**
     * Evaluator for attribute name/value matching (value containing)
     */
    public final class AttributeWithValueContaining: AttributeKeyPair, @unchecked Sendable {
        public override init(_ key: String, _ value: String)throws {
            try super.init(key, value)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            // CSS substring selectors with an empty operand match nothing.
            guard !valueBytes.isEmpty else { return false }
            if let slice = element.attrSlice(keyBytes) {
                if slice.isEmpty { return false }
                if StringUtil.isAscii(slice),
                   StringUtil.isAscii(valueBytes) {
                    return StringUtil.containsLowercaseAscii(slice, valueBytes)
                }
                let string = slice.withUnsafeBytes { String(decoding: $0, as: UTF8.self) }
                return string.lowercased().contains(value)
            }
            if !Element.isAbsAttributeKey(keyBytes) {
                return false
            }
            let bytes = try element.attr(keyBytes)
            if bytes.isEmpty { return false }
            if StringUtil.isAscii(bytes),
               StringUtil.isAscii(valueBytes) {
                return StringUtil.containsLowercaseAscii(bytes, valueBytes)
            }
            return String(decoding: bytes, as: UTF8.self).lowercased().contains(value)
        }

        public override func toString() -> String {
            return "[\(key)*=\(value)]"
        }

    }

    /**
     * Evaluator for attribute name/value matching (value regex matching)
     */
    public final class AttributeWithValueMatching: Evaluator, @unchecked Sendable {
        let key: String
        let keyBytes: [UInt8]
        let pattern: Pattern

        public init(_ key: String, _ pattern: Pattern) {
            self.key = key.trim().lowercased()
            self.keyBytes = self.key.utf8Array
            self.pattern = pattern
            super.init()
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            if let slice = element.attrSlice(keyBytes) {
                let string = slice.withUnsafeBytes { String(decoding: $0, as: UTF8.self) }
                return pattern.hasMatch(in: string)
            }
            if !Element.isAbsAttributeKey(keyBytes) {
                return false
            }
            let bytes = try element.attr(keyBytes)
            if bytes.isEmpty { return false }
            let string = String(decoding: bytes, as: UTF8.self)
            return pattern.hasMatch(in: string)
        }

        public override func toString() -> String {
            return "[\(key)~=\(pattern.toString())]"
        }

    }

    /**
     * Abstract evaluator for attribute name/value matching
     */
    public class AttributeKeyPair: Evaluator, @unchecked Sendable {
        let key: String
        let value: String
        let keyBytes: [UInt8]
        let valueBytes: [UInt8]

        public init(_ key: String, _ value2: String)throws {
            var value2 = value2
            try Validate.notEmpty(string: key)
            try Validate.notEmpty(string: value2)

            self.key = key.trim().lowercased()
            let bytes = value2.utf8
            if bytes.count >= 2, let quote = bytes.first, quote == 0x22 || quote == 0x27, bytes.last == quote {
                value2 = String(decoding: bytes.dropFirst().dropLast(), as: UTF8.self)
            }
            self.value = value2.trim().lowercased()
            self.keyBytes = self.key.utf8Array
            self.valueBytes = self.value.utf8Array
        }

        // Equality and inequality use the same case and whitespace rules, including
        // for virtual abs: attributes. A missing attribute never equals a value.
        fileprivate func matchesValue(of element: Element) throws -> Bool {
            if let slice = element.attrSlice(keyBytes) {
                let needsTrim = (slice.first?.isWhitespace ?? false) || (slice.last?.isWhitespace ?? false)
                let candidate = needsTrim ? slice.trim() : slice
                return valueMatches(candidate)
            }
            if !Element.isAbsAttributeKey(keyBytes) {
                return false
            }
            let bytes = try element.attr(keyBytes)
            if bytes.isEmpty { return false }
            let needsTrim = (bytes.first?.isWhitespace ?? false) || (bytes.last?.isWhitespace ?? false)
            let candidate = needsTrim ? bytes.trim() : bytes
            return valueMatches(ByteSlice.fromArray(candidate))
        }

        @inline(__always)
        private func valueMatches(_ candidate: ByteSlice) -> Bool {
            if StringUtil.isAscii(candidate) {
                return StringUtil.equalsIgnoreCase(valueBytes, candidate)
            }
            return StringUtil.lowercasedAttributeValue(candidate) == ByteSlice.fromArray(valueBytes)
        }

        open override func matches(_ root: Element, _ element: Element)throws->Bool {
            preconditionFailure("self method must be overridden")
        }
    }

    /**
     * Evaluator for any / all element matching
     */
    public final class AllElements: Evaluator, @unchecked Sendable {

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            return true
        }

        public override func toString() -> String {
            return "*"
        }
    }

    /**
     * Evaluator for matching by sibling index number (`e < idx`).
     */
    public final class IndexLessThan: IndexEvaluator, @unchecked Sendable {
        public override init(_ index: Int) {
            super.init(index)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            return try element !== root && element.elementSiblingIndex() < index
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
            guard element !== root else { return false }
            if let context, SelectorEvalContext.isBuiltInElement(element),
               let parent = element.parentNode as? Element,
               let info = context.positionalInfo(for: parent) {
                return (info.siblingIndex[ObjectIdentifier(element)] ?? 0) < index
            }
            return try element.elementSiblingIndex() < index
        }

        public override func toString() -> String {
            return ":lt(\(index))"
        }

    }

    /**
     * Evaluator for matching by sibling index number (`e > idx`).
     */
    public final class IndexGreaterThan: IndexEvaluator, @unchecked Sendable {
        public override init(_ index: Int) {
            super.init(index)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            return try element.elementSiblingIndex() > index
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
            if let context, SelectorEvalContext.isBuiltInElement(element),
               let parent = element.parentNode as? Element,
               let info = context.positionalInfo(for: parent) {
                return (info.siblingIndex[ObjectIdentifier(element)] ?? 0) > index
            }
            return try element.elementSiblingIndex() > index
        }

        public override func toString() -> String {
            return ":gt(\(index))"
        }

    }

    /**
     * Evaluator for matching by sibling index number (`e == idx`)
     */
    public final class IndexEquals: IndexEvaluator, @unchecked Sendable {
        public override init(_ index: Int) {
            super.init(index)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            return try element.elementSiblingIndex() == index
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
            if let context, SelectorEvalContext.isBuiltInElement(element),
               let parent = element.parentNode as? Element,
               let info = context.positionalInfo(for: parent) {
                return (info.siblingIndex[ObjectIdentifier(element)] ?? 0) == index
            }
            return try element.elementSiblingIndex() == index
        }

        public override func toString() -> String {
            return ":eq(\(index))"
        }

    }

    /**
     * Evaluator for matching the last sibling (CSS `:last-child`)
     */
    public final class IsLastChild: Evaluator, @unchecked Sendable {
        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            if let parent = element.parent(), !(parent is Document), element !== root {
                return (try element.nextElementSibling()) == nil
            }
            return false
        }

        public override func toString() -> String {
            return ":last-child"
        }
    }

    public final class IsFirstOfType: IsNthOfType, @unchecked Sendable {
        public init() {
            super.init(0, 1)
        }
        public override func toString() -> String {
            return ":first-of-type"
        }
    }

    public final class IsLastOfType: IsNthLastOfType, @unchecked Sendable {
        public init() {
            super.init(0, 1)
        }
        public override func toString() -> String {
            return ":last-of-type"
        }
    }

    public class CssNthEvaluator: Evaluator, @unchecked Sendable {
        public let a: Int
        public let b: Int

        public init(_ a: Int, _ b: Int) {
            self.a = a
            self.b = b
        }
        public init(_ b: Int) {
            self.a = 0
            self.b = b
        }

        open override func matches(_ root: Element, _ element: Element)throws->Bool {
            let p: Element? = element.parent()
            if (p == nil || (((p as? Document) != nil))) {return false}

            let pos: Int = try calculatePosition(root, element)
            return matchesPosition(pos)
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
            let dynamicType = type(of: self)
            guard dynamicType == IsNthChild.self
                || dynamicType == IsNthLastChild.self
                || dynamicType == IsNthOfType.self
                || dynamicType == IsNthLastOfType.self
                || dynamicType == IsFirstOfType.self
                || dynamicType == IsLastOfType.self else {
                return try matches(root, element)
            }
            let p: Element? = element.parent()
            if (p == nil || (((p as? Document) != nil))) {return false}

            let pos: Int = try calculatePosition(root, element, context)
            return matchesPosition(pos)
        }

        @inline(__always)
        internal func matchesPosition(_ pos: Int) -> Bool {
            guard pos > 0 else { return false }
            if a == 0 { return pos == b }

            // Direction proves n >= 0 without multiplying signed integers.
            // The unsigned difference represents the full Int-to-Int distance,
            // even when signed subtraction would overflow. magnitude handles
            // Int.min without trying to negate it in signed arithmetic.
            let distance: UInt
            if a > 0 {
                guard pos >= b else { return false }
                distance = UInt(bitPattern: pos) &- UInt(bitPattern: b)
            } else {
                guard pos <= b else { return false }
                distance = UInt(bitPattern: b) &- UInt(bitPattern: pos)
            }
            return distance % a.magnitude == 0
        }

        open override func toString() -> String {
            if (a == 0) {
                return ":\(getPseudoClass())(\(b))"
            }
            let offset = b == 0 ? "" : (b > 0 ? "+\(b)" : "\(b)")
            return ":\(getPseudoClass())(\(a)n\(offset))"
        }

        open func getPseudoClass() -> String {
            preconditionFailure("self method must be overridden")
        }
        open func calculatePosition(_ root: Element, _ element: Element)throws->Int {
            preconditionFailure("self method must be overridden")
        }
        internal func calculatePosition(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Int {
            return try calculatePosition(root, element)
        }
    }

    /**
     CSS-compatible Evaluator for `:eq` (CSS `:nth-child`)
     
     - seealso: ``IndexEquals``
     */
    public final class IsNthChild: CssNthEvaluator, @unchecked Sendable {

        public override init(_ a: Int, _ b: Int) {
            super.init(a, b)
        }

        public override func calculatePosition(_ root: Element, _ element: Element)throws->Int {
            return try element.elementSiblingIndex()+1
        }

        internal override func calculatePosition(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Int {
            if let context, SelectorEvalContext.isBuiltInElement(element),
               let parent = element.parentNode as? Element,
               let info = context.positionalInfo(for: parent) {
                return (info.siblingIndex[ObjectIdentifier(element)] ?? 0) + 1
            }
            return try element.elementSiblingIndex() + 1
        }

        public override func getPseudoClass() -> String {
            return "nth-child"
        }
    }

    /**
     CSS pseudo class `:nth-last-child`
     
     - seealso: ``IndexEquals``
     */
    public final class IsNthLastChild: CssNthEvaluator, @unchecked Sendable {
        public override init(_ a: Int, _ b: Int) {
            super.init(a, b)
        }

        public override func calculatePosition(_ root: Element, _ element: Element)throws->Int {
            var i = 0

            if let l = element.parent() {
                i = l.children().array().count
            }
            return i - (try element.elementSiblingIndex())
        }

        internal override func calculatePosition(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Int {
            if let context, SelectorEvalContext.isBuiltInElement(element),
               let parent = element.parentNode as? Element,
               let info = context.positionalInfo(for: parent) {
                return info.totalElements - (info.siblingIndex[ObjectIdentifier(element)] ?? 0)
            }
            return try calculatePosition(root, element)
        }

        public override func getPseudoClass() -> String {
            return "nth-last-child"
        }
    }

    /**
     CSS pseudo class `:nth-of-type`
     */
    public class IsNthOfType: CssNthEvaluator, @unchecked Sendable {
        public override init(_ a: Int, _ b: Int) {
            super.init(a, b)
        }

        open override func calculatePosition(_ root: Element, _ element: Element) -> Int {
            var pos = 0
            let family: Elements? = element.parent()?.children()
            if let array = family?.array() {
                for el in array {
                    // Type identity depends on the name, not serialization traits such as self-closing syntax.
                    if (el.tag().getNameUTF8() == element.tag().getNameUTF8()) {pos+=1}
                    if (el === element) {break}
                }
            }

            return pos
        }

        internal override func calculatePosition(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Int {
            let dynamicType = type(of: self)
            if (dynamicType == IsNthOfType.self || dynamicType == IsFirstOfType.self),
               let context, SelectorEvalContext.isBuiltInElement(element),
               let parent = element.parentNode as? Element,
               let info = context.positionalInfo(for: parent) {
                return info.typePosition[ObjectIdentifier(element)] ?? 0
            }
            return calculatePosition(root, element)
        }

        open override func getPseudoClass() -> String {
            return "nth-of-type"
        }
    }

    public class IsNthLastOfType: CssNthEvaluator, @unchecked Sendable {

        public override init(_ a: Int, _ b: Int) {
            super.init(a, b)
        }

        open override func calculatePosition(_ root: Element, _ element: Element)throws->Int {
            var pos = 0
            if let family = element.parent()?.children() {
                let x = try element.elementSiblingIndex()
                for i in x..<family.array().count {
                    if (family.get(i).tag().getNameUTF8() == element.tag().getNameUTF8()) {
                        pos+=1
                    }
                }
            }

            return pos
        }

        internal override func calculatePosition(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Int {
            let dynamicType = type(of: self)
            if (dynamicType == IsNthLastOfType.self || dynamicType == IsLastOfType.self),
               let context, SelectorEvalContext.isBuiltInElement(element),
               let parent = element.parentNode as? Element,
               let info = context.positionalInfo(for: parent) {
                guard let rank = info.typePosition[ObjectIdentifier(element)] else { return 0 }
                let total = info.typeCounts[ByteSlice.fromArray(element.tag().getNameUTF8())] ?? 0
                return total - rank + 1
            }
            return try calculatePosition(root, element)
        }

        open override func getPseudoClass() -> String {
            return "nth-last-of-type"
        }
    }

    /**
     * Evaluator for matching the first sibling (CSS `:first-child`)
     */
    public final class IsFirstChild: Evaluator, @unchecked Sendable {
        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            let p = element.parent()
            if element !== root, let p, !(p is Document) {
                if SelectorEvalContext.isBuiltInElement(element),
                   SelectorEvalContext.isBuiltInElement(p),
                   p.childNodes.indices.contains(element.siblingIndex),
                   p.childNodes[element.siblingIndex] === element {
                    return (try element.previousElementSibling()) == nil
                }
                return (try element.elementSiblingIndex()) == 0
            }
            return false
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
            let p = element.parent()
            guard element !== root, let p, !(p is Document) else { return false }
            if let context, SelectorEvalContext.isBuiltInElement(element),
               let info = context.positionalInfo(for: p) {
                return (info.siblingIndex[ObjectIdentifier(element)] ?? 0) == 0
            }
            if SelectorEvalContext.isBuiltInElement(element),
               SelectorEvalContext.isBuiltInElement(p),
               p.childNodes.indices.contains(element.siblingIndex),
               p.childNodes[element.siblingIndex] === element {
                return (try element.previousElementSibling()) == nil
            }
            return (try element.elementSiblingIndex()) == 0
        }

        public override func toString() -> String {
            return ":first-child"
        }
    }

    /**
     CSS3 pseudo-class `:root`
     
     - seealso: [`:root` selector](https://www.w3.org/TR/selectors/#root-pseudo)
     */
    public final class IsRoot: Evaluator, @unchecked Sendable {
        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            if root is Document {
                if type(of: root) == Document.self {
                    for node in root.childNodes {
                        if let firstElement = node as? Element {
                            return element === firstElement
                        }
                    }
                    return false
                }
                // Empty and comment-only documents have no document element.
                return element === root.children().first()
            }
            return element === root
        }
        public override func toString() -> String {
            return ":root"
        }
    }

    public final class IsOnlyChild: Evaluator, @unchecked Sendable {
        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            let p = element.parent()
            guard let p, !(p is Document) else { return false }
            let elementType = type(of: element)
            let parentType = type(of: p)
            if (elementType == Element.self || elementType == Document.self || elementType == FormElement.self),
               (parentType == Element.self || parentType == FormElement.self) {
                // Only existence matters. Built-in parent/children views have no
                // callbacks, so no sibling result array needs to be constructed.
                for node in p.childNodes {
                    if let sibling = node as? Element, sibling != element { return false }
                }
                return true
            }
            return element.siblingElements().isEmpty()
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
            let p = element.parent()
            guard let p, !(p is Document) else { return false }
            if let context, SelectorEvalContext.isBuiltInElement(element),
               let info = context.positionalInfo(for: p) {
                if info.totalElements == 0 { return true }
                if info.totalElements == 1 { return info.siblingIndex[ObjectIdentifier(element)] != nil }
                return false
            }
            return try matches(root, element)
        }

        public override func toString() -> String {
            return ":only-child"
        }
    }

    public final class IsOnlyOfType: Evaluator, @unchecked Sendable {
        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            let p = element.parent()
            if (p == nil || (p as? Document) != nil) {return false}

            var pos = 0
            if let family = p?.children().array() {
                for  el in family {
                    if (el.tag().getNameUTF8() == element.tag().getNameUTF8()) {pos+=1}
                }
            }
            return pos == 1
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
            let p = element.parent()
            guard let p, !(p is Document) else { return false }
            if let context, SelectorEvalContext.isBuiltInElement(element),
               let info = context.positionalInfo(for: p) {
                guard info.typePosition[ObjectIdentifier(element)] != nil else { return false }
                let total = info.typeCounts[ByteSlice.fromArray(element.tag().getNameUTF8())] ?? 0
                return total == 1
            }
            return try matches(root, element)
        }

        public override func toString() -> String {
            return ":only-of-type"
        }
    }

    public final class IsEmpty: Evaluator, @unchecked Sendable {
        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            let family: Array<Node> = element.getChildNodes()
            for n in family {
                if let text = n as? TextNode {
                    let isEmpty = type(of: text) == TextNode.self
                        ? text.wholeTextSlice().isEmpty : text.getWholeTextUTF8().isEmpty
                    if !isEmpty { return false }
                } else if let data = n as? DataNode {
                    let isEmpty = type(of: data) == DataNode.self
                        ? data.wholeDataSlice().isEmpty : data.getWholeDataUTF8().isEmpty
                    if !isEmpty { return false }
                } else if !(n is Comment || n is XmlDeclaration || n is DocumentType) {
                    return false
                }
            }
            return true
        }

        public override func toString() -> String {
            return ":empty"
        }
    }

    /**
     * Abstract evaluator for sibling index matching
     */
    public class IndexEvaluator: Evaluator, @unchecked Sendable {
        let index: Int

        public init(_ index: Int) {
            self.index = index
        }
    }

    /// Normalizes whitespace with the same byte rules as `Element.text()`, including non-breaking spaces.
    private static func normalizedSearchText(_ utf8: [UInt8]) -> String {
        let accum = StringBuilder(utf8.count)
        StringUtil.appendNormalisedWhitespace(accum, string: utf8, stripLeading: false)
        return accum.toString()
    }

    /**
     * Evaluator for matching Element (and its descendants) text
     */
    public final class ContainsText: Evaluator, @unchecked Sendable {
        private let searchText: String
        private let searchTextLowerUTF8: [UInt8]?
        /// Same search with its whitespace normalized, if that changes it. The text of an element
        /// is normalized too, except in elements like `<pre>`, where only the original can match.
        private let normalized: ContainsText?

        public init(_ searchText: String) {
            let lowered = searchText.lowercased()
            self.searchText = lowered
            let utf8 = [UInt8](lowered.utf8)
            if utf8.allSatisfy({ $0 < TokeniserStateVars.asciiUpperLimitByte }) {
                self.searchTextLowerUTF8 = utf8
            } else {
                self.searchTextLowerUTF8 = nil
            }
            let normalizedText = Evaluator.normalizedSearchText(utf8)
            self.normalized = normalizedText == lowered ? nil : ContainsText(normalizedText)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            guard !searchText.isEmpty else { return false }
            if let normalized, try normalized.matches(root, element) { return true }
            if let needle = searchTextLowerUTF8 {
                if let slice = element.textUTF8ByteSlice(trimAndNormaliseWhitespace: true),
                   StringUtil.isAscii(slice) {
                    return StringUtil.containsLowercaseAscii(slice, needle)
                }
                return try element.containsNormalizedTextASCII(needle)
            }
            return (try element.text().lowercased().contains(searchText))
        }

        public override func toString() -> String {
            return ":contains(\(searchText)"
        }
    }

    /**
     * Evaluator for matching Element's own text
     */
    public final class ContainsOwnText: Evaluator, @unchecked Sendable {
        private let searchText: String
        private let searchTextLowerUTF8: [UInt8]?
        /// Same search with its whitespace normalized, if that changes it. The text of an element
        /// is normalized too, except in elements like `<pre>`, where only the original can match.
        private let normalized: ContainsOwnText?

        public init(_ searchText: String) {
            let lowered = searchText.lowercased()
            self.searchText = lowered
            let utf8 = [UInt8](lowered.utf8)
            if utf8.allSatisfy({ $0 < TokeniserStateVars.asciiUpperLimitByte }) {
                self.searchTextLowerUTF8 = utf8
            } else {
                self.searchTextLowerUTF8 = nil
            }
            let normalizedText = Evaluator.normalizedSearchText(utf8)
            self.normalized = normalizedText == lowered ? nil : ContainsOwnText(normalizedText)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            guard !searchText.isEmpty else { return false }
            if let normalized, try normalized.matches(root, element) { return true }
            if let needle = searchTextLowerUTF8 {
                if let slice = element.textUTF8ByteSlice(trimAndNormaliseWhitespace: true),
                   StringUtil.isAscii(slice) {
                    return StringUtil.containsLowercaseAscii(slice, needle)
                }
                return element.containsOwnTextASCII(needle)
            }
            return (element.ownText().lowercased().contains(searchText))
        }

        public override func toString() -> String {
            return ":containsOwn(\(searchText)"
        }
    }

    /**
     * Evaluator for matching Element (and its descendants) data. The contents of script and style
     * elements, and comment nodes (etc) are considered data nodes, not text nodes.
     * The search is case insensitive and not whitespace normalized.
     */
    public final class ContainsData: Evaluator, @unchecked Sendable {
        private let searchText: String
        private let searchTextLowerUTF8: [UInt8]?

        public init(_ searchText: String) {
            let lowered = searchText.lowercased()
            self.searchText = lowered
            let utf8 = [UInt8](lowered.utf8)
            if utf8.allSatisfy({ $0 < TokeniserStateVars.asciiUpperLimitByte }) {
                self.searchTextLowerUTF8 = utf8
            } else {
                self.searchTextLowerUTF8 = nil
            }
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            guard !searchText.isEmpty else { return false }
            if let needle = searchTextLowerUTF8, let asciiMatch = element.containsDataASCII(needle) {
                return asciiMatch
            }
            return element.data().lowercased().contains(searchText)
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
            guard !searchText.isEmpty else { return false }
            if let context, root === context.queryRoot,
               let withData = context.elementsWithDataSubtree() {
                guard withData.contains(ObjectIdentifier(element)) else { return false }
            }
            if let needle = searchTextLowerUTF8, let asciiMatch = element.containsDataASCII(needle) {
                return asciiMatch
            }
            return element.data().lowercased().contains(searchText)
        }

        public override func toString() -> String {
            return ":containsData(\(searchText)"
        }
    }

    /**
     * Evaluator for matching Element (and its descendants) text with regex
     */
    public final class Matches: Evaluator, @unchecked Sendable {
        private let pattern: Pattern

        public init(_ pattern: Pattern) {
            self.pattern = pattern
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            return try pattern.hasMatch(in: element.text())
        }

        public override func toString() -> String {
            return ":matches(\(pattern)"
        }
    }

    /**
     * Evaluator for matching Element's own text with regex
     */
    public final class MatchesOwn: Evaluator, @unchecked Sendable {
        private let pattern: Pattern

        public init(_ pattern: Pattern) {
            self.pattern = pattern
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            return pattern.hasMatch(in: element.ownText())
        }

        public override func toString() -> String {
            return ":matchesOwn(\(pattern.toString())"
        }
    }
}

// Parser-built leaves are immutable. Copy only publicly mutable OR nodes and
// the built-in wrappers leading to them before sharing evaluator graphs.
internal extension Evaluator {
    func isolatedCopyForCache() -> Evaluator {
        guard containsMutableOr else { return self }
        if let disjunction = self as? CombiningEvaluator.Or {
            return CombiningEvaluator.Or(disjunction.evaluators.map { $0.isolatedCopyForCache() })
        }
        if let conjunction = self as? CombiningEvaluator.And {
            let children = conjunction.evaluators.map { $0.isolatedCopyForCache() }
            if zip(children, conjunction.evaluators).allSatisfy({ $0 === $1 }) { return self }
            return CombiningEvaluator.And(children)
        }
        guard let structural = self as? StructuralEvaluator else { return self }
        let child = structural.evaluator.isolatedCopyForCache()
        if child === structural.evaluator { return self }
        if type(of: self) == StructuralEvaluator.Has.self {
            let has = self as! StructuralEvaluator.Has
            return StructuralEvaluator.Has(
                child,
                followingSiblings: has.searchesFollowingSiblings,
                immediateSiblingOnly: has.immediateSiblingOnly
            )
        }
        if type(of: self) == StructuralEvaluator.Not.self { return StructuralEvaluator.Not(child) }
        if type(of: self) == StructuralEvaluator.Parent.self { return StructuralEvaluator.Parent(child) }
        if type(of: self) == StructuralEvaluator.ImmediateParent.self { return StructuralEvaluator.ImmediateParent(child) }
        if type(of: self) == StructuralEvaluator.PreviousSibling.self { return StructuralEvaluator.PreviousSibling(child) }
        if type(of: self) == StructuralEvaluator.ImmediatePreviousSibling.self { return StructuralEvaluator.ImmediatePreviousSibling(child) }
        return self
    }
}
