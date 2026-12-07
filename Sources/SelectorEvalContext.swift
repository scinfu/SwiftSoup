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

    init(queryRoot: Element) {
        self.queryRoot = queryRoot
    }

    @inline(__always)
    static func isBuiltInElement(_ element: Element) -> Bool {
        let concreteType = type(of: element)
        return concreteType == Element.self || concreteType == FormElement.self || concreteType == Document.self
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

    func precomputedHasSet(for hasEval: StructuralEvaluator.Has, root: Element) throws -> Set<ObjectIdentifier>? {
        guard root === queryRoot,
              type(of: hasEval) == StructuralEvaluator.Has.self,
              !hasEval.searchesFollowingSiblings,
              hasEval.supportsIndexedCandidateFiltering,
              Collector.isRootIndependent(hasEval.evaluator) else {
            return nil
        }
        let key = ObjectIdentifier(hasEval)
        if let cached = precomputedHasSets[key] {
            return cached
        }
        let matches = try Collector.collect(hasEval.evaluator, root, context: self)
        var ancestors = Set<ObjectIdentifier>()
        if !matches.isEmpty {
            ancestors.reserveCapacity(matches.size() * 2)
            for el in matches.array() where el !== root {
                var parent = el.parent()
                while let current = parent {
                    guard ancestors.insert(ObjectIdentifier(current)).inserted else { break }
                    if current === root { break }
                    parent = current.parent()
                }
            }
        }
        precomputedHasSets[key] = ancestors
        return ancestors
    }
}
