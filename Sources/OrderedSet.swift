//
//  OrderedSet.swift
//  SwiftSoup
//
//  Created by Nabil Chatbi on 12/11/16.
//
import Foundation

/// An ordered, unique collection of objects.
public class OrderedSet<T: Hashable> {
	public typealias Index = Int
	fileprivate var contents = [T: Index]() // Needs to have a value of Index instead of Void for fast removals
	fileprivate var sequencedContents = [T]()

	/**
	Inititalizes an empty ordered set.
	- returns:     An empty ordered set.
	*/
	public init() { }

	/**
	Initializes a new ordered set with the order and contents
	of sequence.
	If an object appears more than once in the sequence it will only appear
	once in the ordered set, at the position of its first occurance.
	- parameter    sequence:   The sequence to initialize the ordered set with.
	- returns:                 An initialized ordered set with the contents of sequence.
	*/
	public init<S: Sequence>(sequence: S) where S.Iterator.Element == T {
		for object in sequence {
			if contents[object] == nil {
				contents[object] = contents.count
				sequencedContents.append(object)
			}
		}
	}

	public required init(arrayLiteral elements: T...) {
		for object in elements {
			if contents[object] == nil {
				contents[object] = contents.count
				sequencedContents.append(object)
			}
		}
	}

	/**
	Locate the index of an object in the ordered set.
	It is preferable to use this method over the global find() for performance reasons.
	- parameter    object: The object to find the index for.
	- returns:             The index of the object, or nil if the object is not in the ordered set.
	*/
	public func index(of object: T) -> Index? {
		if let index = contents[object] {
			return index
		}

		return nil
	}

	/**
	Appends an object to the end of the ordered set.
	- parameter    object: The object to be appended.
	*/
	public func append(_ object: T) {

		if let index = contents.removeValue(forKey: object) {
			// Keep the position, but replace both stored representatives of an equal value.
			contents[object] = index
			sequencedContents[index] = object
		} else {
			contents[object] = contents.count
			sequencedContents.append(object)
		}
	}

	/**
	Appends a sequence of objects to the end of the ordered set.
	- parameter    sequence:   The sequence of objects to be appended.
	*/
	public func append<S: Sequence>(contentsOf sequence: S) where S.Iterator.Element == T {
		var gen = sequence.makeIterator()
		while let object: T = gen.next() {
			append(object)
		}
	}

	/**
	Removes an object from the ordered set.
	If the object exists in the ordered set, it will be removed.
	If it is not the last object in the ordered set, subsequent
	objects will be shifted down one position.
	- parameter    object: The object to be removed.
	*/
	public func remove(_ object: T) {
		if let index = contents.removeValue(forKey: object) {
			sequencedContents.remove(at: index)

			for i in index..<sequencedContents.count {
				contents[sequencedContents[i]] = i
			}
		}
	}

	/**
	Removes the given objects from the ordered set.
	- parameter    objects:    The objects to be removed.
	*/
	public func remove<S: Sequence>(_ objects: S) where S.Iterator.Element == T {
		var minRemovedIndex = sequencedContents.count
		for object in objects {
			if let index = contents.removeValue(forKey: object) {
				if index < minRemovedIndex {
					minRemovedIndex = index
				}
			}
		}
		guard minRemovedIndex < sequencedContents.count else { return }
		var writeIndex = minRemovedIndex
		for readIndex in minRemovedIndex..<sequencedContents.count {
			let item = sequencedContents[readIndex]
			if contents[item] != nil {
				if writeIndex != readIndex {
					sequencedContents[writeIndex] = item
				}
				contents[item] = writeIndex
				writeIndex += 1
			}
		}
		sequencedContents.removeSubrange(writeIndex..<sequencedContents.count)
	}

	/**
	Removes an object at a given index.
	This method will cause a fatal error if you attempt to move an object to an index that is out of bounds.
	- parameter    index:  The index of the object to be removed.
	*/
	public func removeObject(at index: Index) {
		if index < 0 || index >= count {
			fatalError("Attempting to remove an object at an index that does not exist")
		}

		remove(sequencedContents[index])
	}

	/**
	Removes all objects in the ordered set.
	*/
	public func removeAllObjects() {
		contents.removeAll()
		sequencedContents.removeAll()
	}

	/**
	Swaps two objects contained within the ordered set.
	Both objects must exist within the set, or the swap will not occur.
	- parameter    first:  The first object to be swapped.
	- parameter    second: The second object to be swapped.
	*/
	public func swapObject(_ first: T, with second: T) {
		if let firstPosition = contents[first] {
			if let secondPosition = contents[second] {
				guard firstPosition != secondPosition else { return }
				// Arguments identify members; a swap must not replace the stored
				// representatives with equal-but-distinct lookup values.
				let storedFirst = sequencedContents[firstPosition]
				let storedSecond = sequencedContents[secondPosition]
				contents[storedFirst] = secondPosition
				contents[storedSecond] = firstPosition
				sequencedContents.swapAt(firstPosition, secondPosition)
			}
		}
	}

	/**
	Tests if the ordered set contains the given object in O(1) average time.
	- parameter    object: The object to look for.
	- returns:             true if the object is contained in the ordered set, otherwise false.
	*/
	public func contains(_ object: T) -> Bool {
		return contents[object] != nil
	}

	/**
	Tests if the ordered set contains any objects within a sequence.
	- parameter    other:  The sequence to look for the intersection in.
	- returns:             Returns true if the sequence and set contain any equal objects, otherwise false.
	*/
	public func intersects<S: Sequence>(_ other: S) -> Bool where S.Iterator.Element == T {
		var gen = other.makeIterator()
		while let object: T = gen.next() {
			if contains(object) {
				return true
			}
		}

		return false
	}

	/**
	Tests if the ordered set is a subset of another sequence.
	Collections retain their membership checks; other sequences are consumed
	at most once and stop when all members are found. Empty receivers do not
	consume the input. Temporary storage is bounded by the receiver count.
	- parameter    sequence:   The sequence to check.
	- returns:                 true if the sequence contains all objects contained in the receiver, otherwise false.
	*/
	public func isSubset<S: Sequence>(of sequence: S) -> Bool where S.Iterator.Element == T {
		guard !contents.isEmpty else { return true }
		// Collections are restartable and may answer contains without scanning
		// (notably Set, Range, and custom collections). Contiguous standard arrays
		// use O(M) linear contains(), so route them through the O(N + M) set pass.
		let isLinearArray = sequence is [T] || sequence is ArraySlice<T> || sequence is ContiguousArray<T>
		if contents.count == 1 || (!isLinearArray && sequence is any Collection) {
			for object in contents.keys {
				if !sequence.contains(object) { return false }
			}
			return true
		}
		// Sequence need not be restartable. Track required members while
		// consuming a single iterator, without retaining the input's tail.
		var remaining = Set(contents.keys)
		for object in sequence {
			remaining.remove(object)
			if remaining.isEmpty { return true }
		}
		return false
	}

	/**
	Moves an object to a different index, shifting all objects in between the movement.
	This method is a no-op if the object doesn't exist in the set or the index is the
	same that the object is currently at.
	This method will cause a fatal error if you attempt to move an object to an index that is out of bounds.
	- parameter    object: The object to be moved
	- parameter    index:  The index that the object should be moved to.
	*/
	public func moveObject(_ object: T, toIndex index: Index) {
		if index < 0 || index >= count {
			fatalError("Attempting to move an object at an index that does not exist")
		}

		if let position = contents[object] {
			// Return if the client attempted to move to the current index
			if position == index {
				return
			}

			// Keep the stored representative, not a possibly equal incoming object.
			let moved = sequencedContents[position]
			// A one-step move needs only the original direct swap, not a shift loop.
			if position == index - 1 || position == index + 1 {
				let displaced = sequencedContents[index]
				sequencedContents[position] = displaced
				sequencedContents[index] = moved
				contents[moved] = index
				contents[displaced] = position
				return
			}
			if position < index {
				for i in position..<index {
					let shifted = sequencedContents[i + 1]
					sequencedContents[i] = shifted
					contents[shifted] = i
				}
			} else {
				for i in stride(from: position, to: index, by: -1) {
					let shifted = sequencedContents[i - 1]
					sequencedContents[i] = shifted
					contents[shifted] = i
				}
			}
			sequencedContents[index] = moved
			contents[moved] = index
		}
	}

	/**
	Moves an object from one index to a different index, shifting all objects in between the movement.
	This method is a no-op if the index is the same that the object is currently at.
	This method will cause a fatal error if you attempt to move an object fro man index that is out of bounds
	or to an index that is out of bounds.
	- parameter     index:      The index of the object to be moved.
	- parameter     toIndex:    The index that the object should be moved to.
	*/
	public func moveObject(at index: Index, to toIndex: Index) {
		if ((index < 0 || index >= count) || (toIndex < 0 || toIndex >= count)) {
			fatalError("Attempting to move an object at or to an index that does not exist")
		}

		moveObject(self[index], toIndex: toIndex)
	}

	/**
	Inserts an object at a given index, shifting all objects above it up one.
	This method will cause a fatal error if you attempt to insert the object out of bounds.
	If the object already exists in the OrderedSet, this operation is a no-op.
	- parameter    object:     The object to be inserted.
	- parameter    index:      The index to be inserted at.
	*/
	public func insert(_ object: T, at index: Index) {
		if index > count || index < 0 {
			fatalError("Attempting to insert an object at an index that does not exist")
		}

		if contents[object] != nil {
			return
		}

		if index == count {
			append(object)
			return
		}

		// Shift array storage once, then update each affected index once.
		sequencedContents.insert(object, at: index)
		for i in index..<sequencedContents.count {
			contents[sequencedContents[i]] = i
		}
	}

	/**
	Inserts objects at a given index, shifting all objects above it up one.
	This method will cause a fatal error if you attempt to insert the objects out of bounds.
	If an object in objects already exists in the OrderedSet it will not be added. Objects that occur twice
	in the sequence will only be added once.
	- parameter    objects:    The objects to be inserted.
	- parameter    index:      The index to be inserted at.
	*/
	public func insert<S: Sequence>(_ objects: S, at index: Index) where S.Iterator.Element == T {
		if index > count || index < 0 {
			fatalError("Attempting to insert an object at an index that does not exist")
		}

		var toInsert: [T] = []
		for object in objects {
			if contents[object] == nil {
				let seqIdx = index + toInsert.count
				contents[object] = seqIdx
				toInsert.append(object)
			}
		}
		guard !toInsert.isEmpty else { return }

		sequencedContents.insert(contentsOf: toInsert, at: index)
		for i in (index + toInsert.count)..<sequencedContents.count {
			contents[sequencedContents[i]] = i
		}
	}

	/// Returns the last object in the set, or `nil` if the set is empty.
	public var last: T? {
		return sequencedContents.last
	}
}

extension OrderedSet: ExpressibleByArrayLiteral { }

extension OrderedSet where T: Comparable {}

extension OrderedSet {

	public var count: Int {
		return contents.count
	}

	public var isEmpty: Bool {
		return contents.isEmpty
	}

	public var first: T? {
		guard count > 0 else { return nil }
		return sequencedContents[0]
	}

	public func index(after i: Int) -> Int {
		return sequencedContents.index(after: i)
	}

	public var startIndex: Int {
		return 0
	}

	public var endIndex: Int {
		return contents.count
	}

	public subscript(index: Index) -> T {
		get {
			return sequencedContents[index]
		}

		set {
            let oldValue = sequencedContents[index]
            if oldValue == newValue {
                return
            }
            if let _ = contents[newValue] {
                // remove old value and keep existing newValue entry
                contents[oldValue] = nil
                sequencedContents.remove(at: index)
                if index < sequencedContents.count {
                    for i in index..<sequencedContents.count {
                        contents[sequencedContents[i]] = i
                    }
                }
            } else {
                contents[oldValue] = nil
                contents[newValue] = index
                sequencedContents[index] = newValue
            }
		}
	}

}

extension  OrderedSet: Sequence {
	public typealias Iterator = OrderedSetGenerator<T>

	public func makeIterator() -> Iterator {
		return OrderedSetGenerator(set: self)
	}
}

public struct OrderedSetGenerator<T: Hashable>: IteratorProtocol {
	public typealias Element = T
	private var generator: IndexingIterator<[T]>

	public init(set: OrderedSet<T>) {
		generator = set.sequencedContents.makeIterator()
	}

	public mutating func next() -> Element? {
		return generator.next()
	}
}

extension OrderedSetGenerator where T: Comparable {}

public func +<T, S: Sequence> (lhs: OrderedSet<T>, rhs: S) -> OrderedSet<T> where S.Iterator.Element == T {
	let joinedSet = OrderedSet(sequence: lhs)
	joinedSet.append(contentsOf: rhs)

	return joinedSet
}

public func +=<T, S: Sequence> (lhs: inout OrderedSet<T>, rhs: S) where S.Iterator.Element == T {
	lhs.append(contentsOf: rhs)
}

public func -<T, S: Sequence> (lhs: OrderedSet<T>, rhs: S) -> OrderedSet<T> where S.Iterator.Element == T {
	let purgedSet = OrderedSet(sequence: lhs)
	purgedSet.remove(rhs)

	return purgedSet
}

public func -=<T, S: Sequence> (lhs: inout OrderedSet<T>, rhs: S) where S.Iterator.Element == T {
	lhs.remove(rhs)
}

extension OrderedSet: Equatable { }

public func ==<T> (lhs: OrderedSet<T>, rhs: OrderedSet<T>) -> Bool {
	if lhs.count != rhs.count {
		return false
	}

	for object in lhs {
		if lhs.contents[object] != rhs.contents[object] {
			return false
		}
	}

	return true
}

extension OrderedSet: CustomStringConvertible {
	public var description: String {
		let children = map({ "\($0)" }).joined(separator: ", ")
		return "OrderedSet (\(count) object(s)): [\(children)]"
	}
}
