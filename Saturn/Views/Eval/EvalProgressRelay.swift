#if DEBUG
import Foundation
import SaturnCore

@MainActor
final class EvalProgressRelay {
    static let shared = EvalProgressRelay()

    private var listeners: [UUID: (EvalProgress) -> Void] = [:]

    func subscribe(_ listener: @escaping (EvalProgress) -> Void) -> UUID {
        let token = UUID()
        listeners[token] = listener
        return token
    }

    func unsubscribe(_ token: UUID) {
        listeners[token] = nil
    }

    func deliver(_ progress: EvalProgress) {
        for listener in listeners.values { listener(progress) }
    }
}
#endif
