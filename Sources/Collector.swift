//
//  Collector.swift
//  SwiftSoup
//
//  Created by Nabil Chatbi on 22/10/16.
//

import Foundation

/**
 * Collects a list of elements that match the supplied criteria.
 *
 */
open class Collector {

    private init() {
    }


    /**
     Build a list of elements, by visiting root and every descendant of root, and testing it against the evaluator.
     - parameter eval: Evaluator to test elements against
     - parameter root: root of tree to descend
     - returns: list of matches; empty if none
     */
    public static func collect (_ eval: Evaluator, _ root: Element) throws -> Elements {
        let context = SelectorEvalContext(queryRoot: root)
        return try collect(eval, root, context: context)
    }

    internal static func collect(_ eval: Evaluator, _ root: Element, context: SelectorEvalContext?) throws -> Elements {
        if eval is Evaluator.AllElements {
            let elements = Elements()
            var stack: ContiguousArray<Element> = []
            stack.reserveCapacity(root.childNodes.count + 1)
            stack.append(root)
            while let el = stack.popLast() {
                elements.add(el)
                let children = el.childNodes
                var i = children.count
                while i > 0 {
                    i &-= 1
                    if let childEl = children[i] as? Element {
                        stack.append(childEl)
                    }
                }
            }
            return elements
        }
        if let hasEval = eval as? StructuralEvaluator.Has,
           let matchedIds = try SelectorEvalContext.computePrecomputedHasSet(for: hasEval, root: root, context: context) {
            return collectMatchingIdsInDocumentOrder(matchedIds, root: root)
        }
        if let orEval = eval as? CombiningEvaluator.Or,
           type(of: orEval) == CombiningEvaluator.Or.self,
           let indexed = try collectIndexedOr(orEval, root: root, context: context) {
            return indexed
        }
        let elements: Elements = Elements()
        if let andEval = eval as? CombiningEvaluator.And,
           let seeded = try seedCandidates(for: andEval, root: root) {
            let (seedElements, satisfiedIndex) = seeded
            let evaluators = andEval.evaluators
            if seedElements.isEmpty || (evaluators.count == 1 && satisfiedIndex == 0) {
                return seedElements
            }
            elements.reserveCapacity(seedElements.size())
            for el in seedElements.array() {
                var matchesAll = true
                for (idx, evaluator) in evaluators.enumerated() {
                    if idx == satisfiedIndex { continue }
                    // Preserve And.matches catch-and-continue behavior.
                    if (try? evaluator.matches(root, el, context)) == false {
                        matchesAll = false
                        break
                    }
                }
                if matchesAll {
                    elements.add(el)
                }
            }
            return elements
        }
        if let fast = try simpleEvaluatorFastPath(eval, root: root) {
            return fast
        }
        // Manual DFS to reduce NodeTraversor/visitor overhead in hot selector paths.
        var stack: ContiguousArray<Element> = []
        stack.reserveCapacity(root.childNodes.count + 1)
        stack.append(root)
        while let el = stack.popLast() {
            let matched = try eval.matches(root, el, context)
            if matched {
                elements.add(el)
            }
            let children = el.childNodes
            var i = children.count
            while i > 0 {
                i &-= 1
                if let childEl = children[i] as? Element {
                    stack.append(childEl)
                }
            }
        }
        return elements
    }

    // Collect-once/mark-ancestors is valid only when the inner predicate does
    // not depend on the candidate :has root. Relative or structural selectors
    // must use Has.matches for each candidate instead.
    internal static func isRootIndependent(_ eval: Evaluator) -> Bool {
        let dynamicType = type(of: eval)
        if dynamicType == Evaluator.Tag.self ||
            dynamicType == Evaluator.TagEndsWith.self ||
            dynamicType == Evaluator.Id.self ||
            dynamicType == Evaluator.Class.self ||
            dynamicType == Evaluator.Attribute.self ||
            dynamicType == Evaluator.AttributeStarting.self ||
            dynamicType == Evaluator.AttributeWithValue.self ||
            dynamicType == Evaluator.AttributeWithValueNot.self ||
            dynamicType == Evaluator.AttributeWithValueDashMatch.self ||
            dynamicType == Evaluator.AttributeWithValueStarting.self ||
            dynamicType == Evaluator.AttributeWithValueEnding.self ||
            dynamicType == Evaluator.AttributeWithValueContaining.self ||
            dynamicType == Evaluator.AttributeWithValueMatching.self ||
            dynamicType == Evaluator.AllElements.self ||
            dynamicType == Evaluator.IsEmpty.self ||
            dynamicType == Evaluator.IsOnlyChild.self ||
            dynamicType == Evaluator.IsOnlyOfType.self ||
            dynamicType == Evaluator.IsFirstOfType.self ||
            dynamicType == Evaluator.IsLastOfType.self ||
            dynamicType == Evaluator.IsNthChild.self ||
            dynamicType == Evaluator.IsNthLastChild.self ||
            dynamicType == Evaluator.IsNthOfType.self ||
            dynamicType == Evaluator.IsNthLastOfType.self ||
            dynamicType == Evaluator.IndexGreaterThan.self ||
            dynamicType == Evaluator.IndexEquals.self ||
            dynamicType == Evaluator.ContainsText.self ||
            dynamicType == Evaluator.ContainsOwnText.self ||
            dynamicType == Evaluator.ContainsData.self ||
            dynamicType == Evaluator.Matches.self ||
            dynamicType == Evaluator.MatchesOwn.self {
            return true
        }
        if let notEval = eval as? StructuralEvaluator.Not, dynamicType == StructuralEvaluator.Not.self {
            return isRootIndependent(notEval.evaluator)
        }
        if let hasEval = eval as? StructuralEvaluator.Has,
           dynamicType == StructuralEvaluator.Has.self,
           !hasEval.searchesFollowingSiblings {
            return isRootIndependent(hasEval.evaluator)
        }
        if let combined = eval as? CombiningEvaluator,
           dynamicType == CombiningEvaluator.And.self || dynamicType == CombiningEvaluator.Or.self {
            return combined.evaluators.allSatisfy(isRootIndependent)
        }
        return false
    }

    private static func collectMatchingIdsInDocumentOrder(
        _ matchedIds: Set<ObjectIdentifier>,
        root: Element
    ) -> Elements {
        if matchedIds.isEmpty {
            return Elements()
        }
        let elements = Elements()
        elements.reserveCapacity(matchedIds.count)
        var stack: ContiguousArray<Element> = []
        stack.reserveCapacity(root.childNodes.count + 1)
        stack.append(root)
        while let el = stack.popLast() {
            if matchedIds.contains(ObjectIdentifier(el)) {
                elements.add(el)
                if elements.size() == matchedIds.count {
                    break
                }
            }
            let children = el.childNodes
            var i = children.count
            while i > 0 {
                i &-= 1
                if let childEl = children[i] as? Element {
                    stack.append(childEl)
                }
            }
        }
        return elements
    }

    private static func collectIndexedBranch(
        _ branch: Evaluator,
        root: Element,
        context: SelectorEvalContext?
    ) throws -> Elements? {
        if let fast = try simpleEvaluatorFastPath(branch, root: root) {
            return fast
        }
        if let andEval = branch as? CombiningEvaluator.And,
           type(of: andEval) == CombiningEvaluator.And.self,
           let seeded = try seedCandidates(for: andEval, root: root) {
            let (seedElements, satisfiedIndex) = seeded
            let evaluators = andEval.evaluators
            if seedElements.isEmpty || (evaluators.count == 1 && satisfiedIndex == 0) {
                return seedElements
            }
            let filtered = Elements()
            filtered.reserveCapacity(seedElements.size())
            for el in seedElements.array() {
                var matchesAll = true
                for (idx, evaluator) in evaluators.enumerated() {
                    if idx == satisfiedIndex { continue }
                    if (try? evaluator.matches(root, el, context)) == false {
                        matchesAll = false
                        break
                    }
                }
                if matchesAll {
                    filtered.add(el)
                }
            }
            return filtered
        }
        return nil
    }

    private static func collectIndexedOr(
        _ orEval: CombiningEvaluator.Or,
        root: Element,
        context: SelectorEvalContext?
    ) throws -> Elements? {
        guard orEval.supportsIndexedCandidateFiltering,
              !orEval.evaluators.isEmpty else {
            return nil
        }
        var nonEmptyBranches: [Elements] = []
        for branch in orEval.evaluators {
            guard let branchResult = try collectIndexedBranch(branch, root: root, context: context) else {
                return nil
            }
            if !branchResult.isEmpty {
                nonEmptyBranches.append(branchResult)
            }
        }
        if nonEmptyBranches.isEmpty {
            return Elements()
        }
        if nonEmptyBranches.count == 1 {
            return nonEmptyBranches[0]
        }
        var matchedIds = Set<ObjectIdentifier>()
        var uniqueElements: [Element] = []
        for branch in nonEmptyBranches {
            for el in branch.array() {
                if matchedIds.insert(ObjectIdentifier(el)).inserted {
                    uniqueElements.append(el)
                }
            }
        }
        // For small shallow unions, order by root-relative sibling-index path in
        // O(M * depth) instead of walking the full DOM.
        if uniqueElements.count <= 32 && SelectorEvalContext.isBuiltInElement(root) {
            var paths: [(element: Element, path: [Int])] = []
            paths.reserveCapacity(uniqueElements.count)
            var canSortByPath = true
            for el in uniqueElements {
                var revPath: [Int] = []
                var current: Element? = el
                var reachedRoot = false
                while let node = current {
                    if node === root {
                        reachedRoot = true
                        break
                    }
                    if revPath.count >= 64 || !SelectorEvalContext.isBuiltInElement(node) {
                        canSortByPath = false
                        break
                    }
                    revPath.append(node.siblingIndex)
                    current = node.parent()
                }
                if !canSortByPath || !reachedRoot {
                    canSortByPath = false
                    break
                }
                revPath.reverse()
                paths.append((el, revPath))
            }
            if canSortByPath {
                paths.sort { lhs, rhs in
                    lhs.path.lexicographicallyPrecedes(rhs.path)
                }
                return Elements(paths.map(\.element))
            }
        }
        return collectMatchingIdsInDocumentOrder(matchedIds, root: root)
    }

    private static func simpleEvaluatorFastPath(_ eval: Evaluator, root: Element) throws -> Elements? {
        if let idEval = eval as? Evaluator.Id {
            return root.getElementsById(idEval.idBytes)
        }
        if let tagEval = eval as? Evaluator.Tag, type(of: tagEval) == Evaluator.Tag.self {
            return try root.getElementsByTagNormalized(tagEval.tagNameNormal)
        }
        if let classEval = eval as? Evaluator.Class {
            let classBytes = classEval.classNameBytes
            let normalizedClass: [UInt8]
            if !Attributes.containsAsciiUppercase(classBytes) {
                normalizedClass = classBytes
            } else {
                normalizedClass = classBytes.lowercased()
            }
            return root.getElementsByClassNormalizedBytes(normalizedClass)
        }
        if let attrEval = eval as? Evaluator.Attribute {
            return root.getElementsByAttributeNormalized(attrEval.keyBytes)
        }
        if let attrValueEval = eval as? Evaluator.AttributeWithValue {
            if attrValueEval.keyBytes.starts(with: UTF8Arrays.absPrefix) {
                return nil
            }
            return try root.getElementsByAttributeValueNormalized(
                attrValueEval.keyBytes,
                attrValueEval.valueBytes,
                attrValueEval.key,
                attrValueEval.value
            )
        }
        if type(of: eval) == StructuralEvaluator.Root.self {
            return Elements([root])
        }
        return nil
    }

    private static func seedCandidates(for eval: CombiningEvaluator.And, root: Element) throws -> (Elements, Int?)? {
        guard eval.supportsIndexedCandidateFiltering else { return nil }
        let evaluators = eval.evaluators

        // An index may discharge only a predicate it fully proves. Attribute
        // presence is merely a superset for value/regex predicates: nil means
        // every predicate must still be evaluated on the seeded candidates.

        for (idx, evaluator) in evaluators.enumerated() {
            if let idEval = evaluator as? Evaluator.Id {
                return (root.getElementsById(idEval.idBytes), idx)
            }
        }

        for (idx, evaluator) in evaluators.enumerated() {
            if let attrValueEval = evaluator as? Evaluator.AttributeWithValue {
                if attrValueEval.keyBytes.starts(with: UTF8Arrays.absPrefix) {
                    return nil
                }
                return (try root.getElementsByAttributeValueNormalized(
                            attrValueEval.keyBytes,
                            attrValueEval.valueBytes,
                            attrValueEval.key,
                            attrValueEval.value
                        ),
                        idx)
            }
        }

        for (idx, evaluator) in evaluators.enumerated() {
            if let classEval = evaluator as? Evaluator.Class {
                let classBytes = classEval.classNameBytes
                let normalizedClass: [UInt8]
                if !Attributes.containsAsciiUppercase(classBytes) {
                    normalizedClass = classBytes
                } else {
                    normalizedClass = classBytes.lowercased()
                }
                return (root.getElementsByClassNormalizedBytes(normalizedClass),
                        idx)
            }
        }

        for (idx, evaluator) in evaluators.enumerated() {
            if let tagEval = evaluator as? Evaluator.Tag, type(of: tagEval) == Evaluator.Tag.self {
                return (try root.getElementsByTagNormalized(tagEval.tagNameNormal),
                        idx)
            }
        }

        for (idx, evaluator) in evaluators.enumerated() {
            if let attrEval = evaluator as? Evaluator.Attribute {
                return (root.getElementsByAttributeNormalized(attrEval.keyBytes),
                        idx)
            }
        }

        for evaluator in evaluators {
            if let attrMatchingEval = evaluator as? Evaluator.AttributeWithValueMatching {
                let keyBytes = attrMatchingEval.key.utf8Array
                return (root.getElementsByAttributeNormalized(keyBytes), nil)
            }
        }

        for evaluator in evaluators {
            if evaluator is Evaluator.AttributeWithValueNot {
                continue
            }
            if (evaluator is Evaluator.AttributeWithValueStarting ||
                evaluator is Evaluator.AttributeWithValueEnding ||
                evaluator is Evaluator.AttributeWithValueContaining),
               let attrKeyPairEval = evaluator as? Evaluator.AttributeKeyPair {
                return (root.getElementsByAttributeNormalized(attrKeyPairEval.keyBytes), nil)
            }
        }

        return nil
    }

}

private final class Accumulator: NodeVisitor {
    private let root: Element
    private let elements: Elements
    private let eval: Evaluator

    init(_ root: Element, _ elements: Elements, _ eval: Evaluator) {
        self.root = root
        self.elements = elements
        self.eval = eval
    }

    @inlinable
    public func head(_ node: Node, _ depth: Int) {
        guard let el = node as? Element else {
            return
        }
        do {
            if try eval.matches(root, el) {
                elements.add(el)
            }
        } catch {}
    }

    public func tail(_ node: Node, _ depth: Int) {
        // void
    }
}
