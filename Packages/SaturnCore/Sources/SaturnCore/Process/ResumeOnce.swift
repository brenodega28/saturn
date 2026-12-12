import Foundation

final class ResumeOnce<Value: Sendable, Failure: Error>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Failure>?

    init(_ continuation: CheckedContinuation<Value, Failure>) {
        self.continuation = continuation
    }

    @discardableResult
    func resume(returning value: Value) -> Bool {
        take()?.resume(returning: value) != nil
    }

    @discardableResult
    func resume(throwing error: Failure) -> Bool {
        take()?.resume(throwing: error) != nil
    }

    private func take() -> CheckedContinuation<Value, Failure>? {
        lock.withLock {
            defer { continuation = nil }
            return continuation
        }
    }
}
