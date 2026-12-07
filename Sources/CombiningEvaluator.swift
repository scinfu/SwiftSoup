//
//  CombiningEvaluator.swift
//  SwiftSoup
//
//  Created by Nabil Chatbi on 23/10/16.
//

import Foundation

/**
 Base combining (and, or) evaluator.
 */
public class CombiningEvaluator: Evaluator, @unchecked Sendable {

    public private(set) var evaluators: Array<Evaluator>
    internal var _containsMutableOr: Bool = false

    internal override var containsMutableOr: Bool {
        return _containsMutableOr
    }

    public override init() {
        evaluators = Array<Evaluator>()
        super.init()
        _containsMutableOr = (self is CombiningEvaluator.Or)
    }

    public init(_ evaluators: Array<Evaluator>) {
        self.evaluators = evaluators
        super.init()
        _containsMutableOr = (self is CombiningEvaluator.Or) || evaluators.contains { $0.containsMutableOr }
    }

    public init(_ evaluators: Evaluator...) {
        self.evaluators = evaluators
        super.init()
        _containsMutableOr = (self is CombiningEvaluator.Or) || evaluators.contains { $0.containsMutableOr }
    }

    func rightMostEvaluator() -> Evaluator? {
        return evaluators.last
    }

    func replaceRightMostEvaluator(_ replacement: Evaluator) {
        evaluators[evaluators.count - 1] = replacement
        if !(self is CombiningEvaluator.Or) {
            _containsMutableOr = evaluators.contains { $0.containsMutableOr }
        }
    }

    public final class And: CombiningEvaluator, @unchecked Sendable {
        public override func matches(_ root: Element, _ node: Element) -> Bool {
            for evaluator in self.evaluators {
                do {
                    if (try !evaluator.matches(root, node)) {
                        return false
                    }
                } catch {}
            }

            return true
        }

        internal override func matches(_ root: Element, _ node: Element, _ context: SelectorEvalContext?) -> Bool {
            for evaluator in self.evaluators {
                do {
                    if (try !evaluator.matches(root, node, context)) {
                        return false
                    }
                } catch {}
            }
            return true
        }

        public override func toString() -> String {
            let array: [String] = evaluators.map { String($0.toString()) }
            return StringUtil.join(array, sep: " ")
        }
    }

    public final class Or: CombiningEvaluator, @unchecked Sendable {
        
        public func add(_ evaluator: Evaluator) {
            evaluators.append(evaluator)
        }

        public override func matches(_ root: Element, _ node: Element) -> Bool {
            for evaluator in self.evaluators {
                do {
                    if (try evaluator.matches(root, node)) {
                        return true
                    }
                } catch {}
            }
            return false
        }

        internal override func matches(_ root: Element, _ node: Element, _ context: SelectorEvalContext?) -> Bool {
            for evaluator in self.evaluators {
                do {
                    if (try evaluator.matches(root, node, context)) {
                        return true
                    }
                } catch {}
            }
            return false
        }

        public override func toString() -> String {
            return ":or\(evaluators.map {String($0.toString())})"
        }
    }
}
