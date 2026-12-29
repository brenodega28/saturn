import Foundation
import SaturnCore

enum PendingChatCommands {
    struct UpdateSpecWorker: DaemonCommand {
        typealias Response = SpecDraftInfo
        static let name = "chat.updateSpecWorker"
        var chatID: Int64
        var draftID: String?
        var taskKey: String?
        var index: Int
        var role: String?
        var model: String?
    }

    struct StopTask: DaemonCommand {
        struct Stopped: Codable, Sendable, Equatable {
            var stoppedAt: Date
        }

        typealias Response = Stopped
        static let name = "chat.stopTask"
        var chatID: Int64
    }
}
