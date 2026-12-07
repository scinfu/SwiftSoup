//
//  SelectorEvalContext.swift
//  SwiftSoup
//

import Foundation

/// Per-query evaluation cache for structural memoization, precomputed
/// root-independent `:has(...)` sets, and per-parent positional lookups.
///
/// Created internally for a single selector evaluation pass and discarded
/// immediately afterward so it never retains DOM nodes across mutations.
internal final class SelectorEvalContext {
    let queryRoot: Element

    struct EvalMemoKey: Hashable {
        let evaluator: ObjectIdentifier
        let root: ObjectIdentifier
        let element: ObjectIdentifier
    }

    struct ParentPositionalInfo {
        let totalElements: Int
        let siblingIndex: [ObjectIdentifier: Int]
        let typePosition: [ObjectIdentifier: Int]
        let typeCounts: [ByteSlice: Int]
    }

    var structuralMemo: [EvalMemoKey: Bool] = [:]
    var precomputedHasSets: [ObjectIdentifier: Set<ObjectIdentifier>] = [:]
    var positionalCache: [ObjectIdentifier: ParentPositionalInfo] = [:]
    private var cachedElementsWithData: Set<ObjectIdentifier>? = nil
    private var hasComputedElementsWithData: Bool = false

    init(queryRoot: Element) {
        self.queryRoot = queryRoot
    }

    @inline(__always)
    static func isBuiltInElement(_ element: Element) -> Bool {
        let concreteType = type(of: element)
        return concreteType == Element.self || concreteType == FormElement.self || concreteType == Document.self
    }

    /// Computes once per query the set of elements under `queryRoot` whose subtree
    /// contains at least one `DataNode` or `Comment`, allowing `:containsData(...)`
    /// to reject data-free subtrees in O(1).
    func elementsWithDataSubtree() -> Set<ObjectIdentifier>? {
        guard Self.isBuiltInElement(queryRoot) else { return nil }
        if hasComputedElementsWithData {
            return cachedElementsWithData
        }
        hasComputedElementsWithData = true
        var result = Set<ObjectIdentifier>()
        var stack: ContiguousArray<Element> = [queryRoot]
        while let el = stack.popLast() {
            if !Self.isBuiltInElement(el) {
                cachedElementsWithData = nil
                return nil
            }
            var hasDirectData = false
            let children = el.childNodes
            var i = children.count
            while i > 0 {
                i &-= 1
                let child = children[i]
                if let childEl = child as? Element {
                    stack.append(childEl)
                } else if child is DataNode || child is Comment {
                    hasDirectData = true
                }
            }
            if hasDirectData {
                var current: Element? = el
                while let ancestor = current {
                    guard result.insert(ObjectIdentifier(ancestor)).inserted else { break }
                    if ancestor === queryRoot { break }
                    current = ancestor.parent()
                }
            }
        }
        cachedElementsWithData = result
        return result
    }

    func positionalInfo(for parent: Element) -> ParentPositionalInfo? {
        guard Self.isBuiltInElement(parent) else { return nil }
        let parentId = ObjectIdentifier(parent)
        if let cached = positionalCache[parentId] {
            return cached
        }
        let childNodes = parent.childNodes
        var totalElements = 0
        var siblingIndex: [ObjectIdentifier: Int] = [:]
        siblingIndex.reserveCapacity(childNodes.count)
        var typePosition: [ObjectIdentifier: Int] = [:]
        typePosition.reserveCapacity(childNodes.count)
        var typeCounts: [ByteSlice: Int] = [:]
        for child in childNodes {
            guard let childEl = child as? Element else { continue }
            let id = ObjectIdentifier(childEl)
            siblingIndex[id] = totalElements
            totalElements &+= 1
            let rawTag = ByteSlice.fromArray(childEl.tag().getNameUTF8())
            let nextRank = (typeCounts[rawTag] ?? 0) &+ 1
            typeCounts[rawTag] = nextRank
            typePosition[id] = nextRank
        }
        let info = ParentPositionalInfo(
            totalElements: totalElements,
            siblingIndex: siblingIndex,
            typePosition: typePosition,
            typeCounts: typeCounts
        )
        positionalCache[parentId] = info
        return info
    }

    internal enum PrecomputableHasShape {
        /// `:has(E)` where `E` is root-independent.
        case descendant(Evaluator)
        /// `:has(> E)` where `E` is root-independent.
        case immediateChild(Evaluator)
        /// `:has(A > B)` where `A` and `B` are root-independent.
        case parentChild(parent: Evaluator, child: Evaluator)
        /// `:has(A B)` where `A` and `B` are root-independent.
        case ancestorDescendant(ancestor: Evaluator, descendant: Evaluator)
        /// `:has(A + B)` or `:has(A ~ B)` where `A` and `B` are root-independent.
        case siblingPair(sibling: StructuralEvaluator, target: Evaluator)
    }

    internal static func precomputableHasShape(for hasEval: StructuralEvaluator.Has) -> PrecomputableHasShape? {
        guard type(of: hasEval) == StructuralEvaluator.Has.self,
              !hasEval.searchesFollowingSiblings,
              hasEval.supportsIndexedCandidateFiltering else {
            return nil
        }
        let inner = hasEval.evaluator
        if Collector.isRootIndependent(inner) {
            return .descendant(inner)
        }
        guard let andEval = inner as? CombiningEvaluator.And,
              type(of: andEval) == CombiningEvaluator.And.self,
              andEval.evaluators.count == 2 else {
            return nil
        }
        let pairs: [(Evaluator, Evaluator)] = [
            (andEval.evaluators[0], andEval.evaluators[1]),
            (andEval.evaluators[1], andEval.evaluators[0])
        ]
        for (structuralCandidate, target) in pairs {
            guard Collector.isRootIndependent(target) else { continue }
            let sType = type(of: structuralCandidate)
            if sType == StructuralEvaluator.ImmediateParent.self,
               let imm = structuralCandidate as? StructuralEvaluator.ImmediateParent {
                if type(of: imm.evaluator) == StructuralEvaluator.Root.self {
                    return .immediateChild(target)
                }
                if Collector.isRootIndependent(imm.evaluator) {
                    return .parentChild(parent: imm.evaluator, child: target)
                }
            } else if sType == StructuralEvaluator.Parent.self,
                      let par = structuralCandidate as? StructuralEvaluator.Parent,
                      Collector.isRootIndependent(par.evaluator) {
                return .ancestorDescendant(ancestor: par.evaluator, descendant: target)
            } else if (sType == StructuralEvaluator.ImmediatePreviousSibling.self ||
                       sType == StructuralEvaluator.PreviousSibling.self),
                      let sib = structuralCandidate as? StructuralEvaluator,
                      Collector.isRootIndependent(sib.evaluator) {
                return .siblingPair(sibling: sib, target: target)
            }
        }
        return nil
    }

    private static func markAncestors(startingAt start: Element, root: Element, into set: inout Set<ObjectIdentifier>) {
        var current: Element? = start
        while let node = current {
            guard set.insert(ObjectIdentifier(node)).inserted else { break }
            if node === root { break }
            current = node.parent()
        }
    }

    internal static func computePrecomputedHasSet(
        for hasEval: StructuralEvaluator.Has,
        root: Element,
        context: SelectorEvalContext?
    ) throws -> Set<ObjectIdentifier>? {
        guard let shape = precomputableHasShape(for: hasEval) else {
            return nil
        }
        var result = Set<ObjectIdentifier>()
        switch shape {
        case .descendant(let inner):
            let matches = try Collector.collect(inner, root, context: context)
            if !matches.isEmpty {
                result.reserveCapacity(matches.size() * 2)
                for el in matches.array() where el !== root {
                    if let parent = el.parent() {
                        markAncestors(startingAt: parent, root: root, into: &result)
                    }
                }
            }
        case .immediateChild(let inner):
            let matches = try Collector.collect(inner, root, context: context)
            if !matches.isEmpty {
                result.reserveCapacity(matches.size())
                for el in matches.array() where el !== root {
                    if let parent = el.parent() {
                        result.insert(ObjectIdentifier(parent))
                    }
                }
            }
        case .parentChild(let parentEval, let childEval):
            let matches = try Collector.collect(childEval, root, context: context)
            if !matches.isEmpty {
                result.reserveCapacity(matches.size() * 2)
                for el in matches.array() where el !== root {
                    if let parent = el.parent(),
                       (try? parentEval.matches(root, parent, context)) == true {
                        markAncestors(startingAt: parent, root: root, into: &result)
                    }
                }
            }
        case .ancestorDescendant(let ancestorEval, let descendantEval):
            // Single O(N) top-down DFS tracking the deepest active ancestor matching `ancestorEval`.
            var stack: [(element: Element, deepestAncestor: Element?)] = [(root, nil)]
            while let entry = stack.popLast() {
                let el = entry.element
                let activeAncestor = entry.deepestAncestor
                if el !== root,
                   let deepestA = activeAncestor,
                   (try? descendantEval.matches(root, el, context)) == true {
                    markAncestors(startingAt: deepestA, root: root, into: &result)
                }
                let nextDeepest: Element?
                if (try? ancestorEval.matches(root, el, context)) == true {
                    nextDeepest = el
                } else {
                    nextDeepest = activeAncestor
                }
                let children = el.childNodes
                var i = children.count
                while i > 0 {
                    i &-= 1
                    if let childEl = children[i] as? Element {
                        stack.append((childEl, nextDeepest))
                    }
                }
            }
        case .siblingPair(let siblingEval, let targetEval):
            let matches = try Collector.collect(targetEval, root, context: context)
            if !matches.isEmpty {
                result.reserveCapacity(matches.size() * 2)
                for el in matches.array() where el !== root {
                    if (try? siblingEval.matches(root, el, context)) == true,
                       let parent = el.parent() {
                        markAncestors(startingAt: parent, root: root, into: &result)
                    }
                }
            }
        }
        return result
    }

    func precomputedHasSet(for hasEval: StructuralEvaluator.Has, root: Element) throws -> Set<ObjectIdentifier>? {
        guard root === queryRoot else {
            return nil
        }
        let key = ObjectIdentifier(hasEval)
        if let cached = precomputedHasSets[key] {
            return cached
        }
        guard let computed = try Self.computePrecomputedHasSet(for: hasEval, root: root, context: self) else {
            return nil
        }
        precomputedHasSets[key] = computed
        return computed
    }
}
