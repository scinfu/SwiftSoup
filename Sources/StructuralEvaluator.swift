//
//  StructuralEvaluator.swift
//  SwiftSoup
//
//  Created by Nabil Chatbi on 23/10/16.
//

import Foundation

/**
 Base structural evaluator.
 */
public class StructuralEvaluator: Evaluator, @unchecked Sendable {
    let evaluator: Evaluator
    private let _containsMutableOr: Bool

    internal override var containsMutableOr: Bool {
        return _containsMutableOr
    }

    public init(_ evaluator: Evaluator) {
        self.evaluator = evaluator
        self._containsMutableOr = evaluator.containsMutableOr
    }

    public class Root: Evaluator, @unchecked Sendable {
        public override func matches(_ root: Element, _ element: Element) -> Bool {
            return root === element
        }
    }

    public class Has: StructuralEvaluator, @unchecked Sendable {
        /// Whether matching this relative selector may leave the candidate's
        /// descendant subtree through a leading sibling combinator.
        let searchesFollowingSiblings: Bool
        /// Whether the leading sibling combinator was `+` (immediate next sibling).
        let immediateSiblingOnly: Bool

        public override init(_ evaluator: Evaluator) {
            self.searchesFollowingSiblings = false
            self.immediateSiblingOnly = false
            super.init(evaluator)
        }

        init(_ evaluator: Evaluator, followingSiblings: Bool, immediateSiblingOnly: Bool = false) {
            self.searchesFollowingSiblings = followingSiblings
            self.immediateSiblingOnly = immediateSiblingOnly
            super.init(evaluator)
        }

        /// Returns true when a leading `+` relative selector cannot match any
        /// sibling beyond `element.nextElementSibling()` (for example `:has(+ div > span)`),
        /// while returning false for chained sibling combinators like `:has(+ div ~ span)`.
        private static func restrictsToImmediateSiblingSubtree(_ eval: Evaluator) -> Bool {
            let dynamicType = type(of: eval)
            if dynamicType == ImmediatePreviousSibling.self,
               let imm = eval as? ImmediatePreviousSibling,
               type(of: imm.evaluator) == Root.self {
                return true
            }
            if dynamicType == PreviousSibling.self || dynamicType == ImmediatePreviousSibling.self {
                return false
            }
            if dynamicType == Parent.self || dynamicType == ImmediateParent.self,
               let structural = eval as? StructuralEvaluator {
                return restrictsToImmediateSiblingSubtree(structural.evaluator)
            }
            if dynamicType == CombiningEvaluator.And.self,
               let andEval = eval as? CombiningEvaluator.And {
                var anchoredToImmediateSibling = false
                for sub in andEval.evaluators {
                    let subType = type(of: sub)
                    if subType == PreviousSibling.self {
                        return false
                    }
                    if subType == ImmediatePreviousSibling.self,
                       let imm = sub as? ImmediatePreviousSibling {
                        if type(of: imm.evaluator) == Root.self {
                            anchoredToImmediateSibling = true
                        } else {
                            return false
                        }
                    } else if subType == Parent.self || subType == ImmediateParent.self {
                        if restrictsToImmediateSiblingSubtree(sub) {
                            anchoredToImmediateSibling = true
                        }
                    }
                }
                return anchoredToImmediateSibling
            }
            return false
        }

        /// Detects direct sibling-relative shapes `:has(+ E)` and `:has(~ E)`
        /// where `E` is root-independent.
        private func simpleSiblingHasShape() -> (immediate: Bool, inner: Evaluator)? {
            guard searchesFollowingSiblings,
                  let andEval = evaluator as? CombiningEvaluator.And,
                  type(of: andEval) == CombiningEvaluator.And.self,
                  andEval.evaluators.count == 2 else {
                return nil
            }
            let first = andEval.evaluators[0]
            let second = andEval.evaluators[1]
            if let imm = first as? ImmediatePreviousSibling,
               type(of: imm) == ImmediatePreviousSibling.self,
               type(of: imm.evaluator) == Root.self,
               Collector.isRootIndependent(second) {
                return (true, second)
            }
            if let imm = second as? ImmediatePreviousSibling,
               type(of: imm) == ImmediatePreviousSibling.self,
               type(of: imm.evaluator) == Root.self,
               Collector.isRootIndependent(first) {
                return (true, first)
            }
            if let prev = first as? PreviousSibling,
               type(of: prev) == PreviousSibling.self,
               type(of: prev.evaluator) == Root.self,
               Collector.isRootIndependent(second) {
                return (false, second)
            }
            if let prev = second as? PreviousSibling,
               type(of: prev) == PreviousSibling.self,
               type(of: prev.evaluator) == Root.self,
               Collector.isRootIndependent(first) {
                return (false, first)
            }
            return nil
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            return try matches(root, element, nil)
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
            guard type(of: self) == StructuralEvaluator.Has.self else {
                return try matches(root, element)
            }
            if let context {
                if let precomputed = try context.precomputedHasSet(for: self, root: root) {
                    return precomputed.contains(ObjectIdentifier(element))
                }
                if supportsIndexedCandidateFiltering,
                   SelectorEvalContext.isBuiltInElement(element),
                   let shape = simpleSiblingHasShape() {
                    if shape.immediate {
                        guard let next = try element.nextElementSibling() else { return false }
                        return (try? shape.inner.matches(root, next, context)) == true
                    } else {
                        let evalId = ObjectIdentifier(self)
                        let rootId = ObjectIdentifier(context.queryRoot)
                        let startKey = SelectorEvalContext.EvalMemoKey(
                            evaluator: evalId, root: rootId, element: ObjectIdentifier(element)
                        )
                        if let cached = context.structuralMemo[startKey] {
                            return cached
                        }
                        var path: [SelectorEvalContext.EvalMemoKey] = [startKey]
                        var matched = false
                        var next = try element.nextElementSibling()
                        while let current = next {
                            if (try? shape.inner.matches(context.queryRoot, current, context)) == true {
                                matched = true
                                break
                            }
                            let nextKey = SelectorEvalContext.EvalMemoKey(
                                evaluator: evalId, root: rootId, element: ObjectIdentifier(current)
                            )
                            if let cached = context.structuralMemo[nextKey] {
                                matched = cached
                                break
                            }
                            path.append(nextKey)
                            next = try current.nextElementSibling()
                        }
                        for key in path {
                            context.structuralMemo[key] = matched
                        }
                        return matched
                    }
                }
                if supportsIndexedCandidateFiltering {
                    let memoKey = SelectorEvalContext.EvalMemoKey(
                        evaluator: ObjectIdentifier(self),
                        root: ObjectIdentifier(root),
                        element: ObjectIdentifier(element)
                    )
                    if let cached = context.structuralMemo[memoKey] {
                        return cached
                    }
                    let matched = try evaluateRelativeHas(element, context: context)
                    context.structuralMemo[memoKey] = matched
                    return matched
                }
            }
            return try evaluateRelativeHas(element, context: context)
        }

        private func evaluateRelativeHas(_ element: Element, context: SelectorEvalContext?) throws -> Bool {
            var stack: [Element] = []
            if searchesFollowingSiblings {
                if immediateSiblingOnly && Self.restrictsToImmediateSiblingSubtree(evaluator) {
                    if let next = try element.nextElementSibling() {
                        stack.append(next)
                    }
                } else {
                    var sibling = try element.nextElementSibling()
                    while let current = sibling {
                        stack.append(current)
                        sibling = try current.nextElementSibling()
                    }
                    stack.reverse()
                }
            } else {
                let children = element.childNodes
                if !children.isEmpty {
                    for child in children.reversed() {
                        if let childEl = child as? Element {
                            stack.append(childEl)
                        }
                    }
                }
            }
            while let current = stack.popLast() {
                do {
                    if try evaluator.matches(element, current, context) {
                        return true
                    }
                } catch {}
                let currentChildren = current.childNodes
                if !currentChildren.isEmpty {
                    for child in currentChildren.reversed() {
                        if let childEl = child as? Element {
                            stack.append(childEl)
                        }
                    }
                }
            }
            return false
        }

        public override func toString() -> String {
            return ":has(\(evaluator.toString()))"
        }
    }

    public class Not: StructuralEvaluator, @unchecked Sendable {
        public override init(_ evaluator: Evaluator) {
            super.init(evaluator)
        }

        public override func matches(_ root: Element, _ node: Element) -> Bool {
            do {
                return try !evaluator.matches(root, node)
            } catch {}
            return false
        }

        internal override func matches(_ root: Element, _ node: Element, _ context: SelectorEvalContext?) -> Bool {
            guard type(of: self) == StructuralEvaluator.Not.self else {
                return matches(root, node)
            }
            do {
                return try !evaluator.matches(root, node, context)
            } catch {}
            return false
        }

        public override func toString() -> String {
            return ":not\(evaluator.toString())"
        }
    }

    public class Parent: StructuralEvaluator, @unchecked Sendable {
        public override init(_ evaluator: Evaluator) {
            super.init(evaluator)
        }

        public override func matches(_ root: Element, _ element: Element) -> Bool {
            if (root == element) {
                return false
            }

            var parent = element.parent()
            while let current = parent {
                do {
                    if try evaluator.matches(root, current) {
                        return true
                    }
                } catch {}

                if current == root {
                    break
                }
                parent = current.parent()
            }
            return false
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) -> Bool {
            guard type(of: self) == StructuralEvaluator.Parent.self else {
                return matches(root, element)
            }
            if root === element {
                return false
            }
            guard let context,
                  supportsIndexedCandidateFiltering,
                  SelectorEvalContext.isBuiltInElement(element) else {
                var parent = element.parent()
                while let current = parent {
                    do {
                        if try evaluator.matches(root, current, context) {
                            return true
                        }
                    } catch {}
                    if current == root { break }
                    parent = current.parent()
                }
                return false
            }
            let evalId = ObjectIdentifier(self)
            let rootId = ObjectIdentifier(root)
            let startKey = SelectorEvalContext.EvalMemoKey(
                evaluator: evalId, root: rootId, element: ObjectIdentifier(element)
            )
            if let cached = context.structuralMemo[startKey] {
                return cached
            }
            var path: [SelectorEvalContext.EvalMemoKey] = [startKey]
            var matched = false
            var parent = element.parent()
            while let current = parent {
                if (try? evaluator.matches(root, current, context)) == true {
                    matched = true
                    break
                }
                if current === root {
                    break
                }
                if SelectorEvalContext.isBuiltInElement(current) {
                    let parentKey = SelectorEvalContext.EvalMemoKey(
                        evaluator: evalId, root: rootId, element: ObjectIdentifier(current)
                    )
                    if let cached = context.structuralMemo[parentKey] {
                        matched = cached
                        break
                    }
                    path.append(parentKey)
                }
                parent = current.parent()
            }
            for key in path {
                context.structuralMemo[key] = matched
            }
            return matched
        }

        public override func toString() -> String {
            return ":parent\(evaluator.toString())"
        }
    }

    public class ImmediateParent: StructuralEvaluator, @unchecked Sendable {
        public override init(_ evaluator: Evaluator) {
            super.init(evaluator)
        }

        public override func matches(_ root: Element, _ element: Element) -> Bool {
            if (root == element) {
                return false
            }

            if let parent = element.parent() {
                do {
                    return try evaluator.matches(root, parent)
                } catch {}
            }

            return false
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) -> Bool {
            guard type(of: self) == StructuralEvaluator.ImmediateParent.self else {
                return matches(root, element)
            }
            if root === element {
                return false
            }
            if let parent = element.parent() {
                do {
                    return try evaluator.matches(root, parent, context)
                } catch {}
            }
            return false
        }

        public override func toString() -> String {
            return ":ImmediateParent\(evaluator.toString())"
        }
    }

    public class PreviousSibling: StructuralEvaluator, @unchecked Sendable {
        public override init(_ evaluator: Evaluator) {
            super.init(evaluator)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            if (root == element) {
            return false
            }

            var prev = try element.previousElementSibling()

            while (prev != nil) {
                do {
                if (try evaluator.matches(root, prev!)) {
                    return true
                }
                } catch {}

                prev = try prev!.previousElementSibling()
            }
            return false
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
            guard type(of: self) == StructuralEvaluator.PreviousSibling.self else {
                return try matches(root, element)
            }
            if root === element {
                return false
            }
            guard let context,
                  supportsIndexedCandidateFiltering,
                  SelectorEvalContext.isBuiltInElement(element) else {
                var prev = try element.previousElementSibling()
                while let current = prev {
                    do {
                        if try evaluator.matches(root, current, context) {
                            return true
                        }
                    } catch {}
                    prev = try current.previousElementSibling()
                }
                return false
            }
            let evalId = ObjectIdentifier(self)
            let rootId = ObjectIdentifier(root)
            let startKey = SelectorEvalContext.EvalMemoKey(
                evaluator: evalId, root: rootId, element: ObjectIdentifier(element)
            )
            if let cached = context.structuralMemo[startKey] {
                return cached
            }
            var path: [SelectorEvalContext.EvalMemoKey] = [startKey]
            var matched = false
            var prev = try element.previousElementSibling()
            while let current = prev {
                if (try? evaluator.matches(root, current, context)) == true {
                    matched = true
                    break
                }
                if current !== root && SelectorEvalContext.isBuiltInElement(current) {
                    let prevKey = SelectorEvalContext.EvalMemoKey(
                        evaluator: evalId, root: rootId, element: ObjectIdentifier(current)
                    )
                    if let cached = context.structuralMemo[prevKey] {
                        matched = cached
                        break
                    }
                    path.append(prevKey)
                }
                prev = try current.previousElementSibling()
            }
            for key in path {
                context.structuralMemo[key] = matched
            }
            return matched
        }

        public override func toString() -> String {
            return ":prev*\(evaluator.toString())"
        }
    }

    class ImmediatePreviousSibling: StructuralEvaluator, @unchecked Sendable {
        public override init(_ evaluator: Evaluator) {
            super.init(evaluator)
        }

        public override func matches(_ root: Element, _ element: Element)throws->Bool {
            if (root == element) {
                return false
            }

            if let prev = try element.previousElementSibling() {
                do {
                    return try evaluator.matches(root, prev)
                } catch {}
            }
            return false
        }

        internal override func matches(_ root: Element, _ element: Element, _ context: SelectorEvalContext?) throws -> Bool {
            guard type(of: self) == StructuralEvaluator.ImmediatePreviousSibling.self else {
                return try matches(root, element)
            }
            if root === element {
                return false
            }
            if let prev = try element.previousElementSibling() {
                do {
                    return try evaluator.matches(root, prev, context)
                } catch {}
            }
            return false
        }

        public override func toString() -> String {
            return ":prev\(evaluator.toString())"
        }
    }
}
