// CSS matches code points, not Swift's canonically equivalent String values.
// Keep the original String storage; equality and hashing both operate on exact
// UTF-8 bytes so canonically equivalent distinct byte sequences do not collide.
@usableFromInline
struct SelectorQueryKey: Hashable, Sendable {
    private let query: String

    @usableFromInline
    init(_ query: String) {
        self.query = query
    }

    @usableFromInline
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.query.utf8.elementsEqual(rhs.query.utf8)
    }

    @usableFromInline
    func hash(into hasher: inout Hasher) {
        let utf8 = query.utf8
        hasher.combine(utf8.count)
        let hashed = utf8.withContiguousStorageIfAvailable { buffer in
            hasher.combine(bytes: UnsafeRawBufferPointer(buffer))
            return true
        }
        if hashed == nil {
            let bytes = Array(utf8)
            bytes.withUnsafeBytes { hasher.combine(bytes: $0) }
        }
    }
}
