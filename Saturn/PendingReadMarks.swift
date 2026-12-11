import Foundation
import os

@MainActor
final class PendingReadMarks {
    typealias Sender = @MainActor (Int64) async throws -> Void

    private static let logger = Logger(subsystem: "app.saturn", category: "read-marks")
    private var pending: Set<Int64> = []
    private let send: Sender
    private let isConnected: @MainActor () -> Bool

    init(isConnected: @escaping @MainActor () -> Bool, send: @escaping Sender) {
        self.isConnected = isConnected
        self.send = send
    }

    var ids: Set<Int64> { pending }

    func markViewed(_ chatID: Int64) {
        guard isConnected() else {
            pending.insert(chatID)
            return
        }
        dispatch(chatID)
    }

    func flush() {
        let ids = pending
        pending = []
        ids.forEach(dispatch)
    }

    private func dispatch(_ chatID: Int64) {
        Task { @MainActor [send] in
            do {
                try await send(chatID)
            } catch {
                Self.logger.error("Couldn’t mark chat \(chatID) as read: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
