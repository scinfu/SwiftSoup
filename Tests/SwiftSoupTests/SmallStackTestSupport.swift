import Foundation

func runOnSmallStack(_ body: @escaping @Sendable () -> Void) -> Bool {
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        defer { done.signal() }
        body()
    }
    thread.stackSize = 512 * 1024
    thread.start()
    return done.wait(timeout: .now() + 30) == .success
}

struct UncheckedSendable<Value>: @unchecked Sendable {
    let value: Value
}

final class LockedTestValue<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value?

    func store(_ value: Value) {
        lock.lock()
        self.value = value
        lock.unlock()
    }

    func load() -> Value? {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
