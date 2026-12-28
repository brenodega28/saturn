import Foundation

struct GuestCommanderState: Codable, Sendable, Equatable {
    struct GuestLink: Codable, Sendable, Equatable {
        var homeDaemon: DaemonID
        var homeChatID: Int64
        var guestChatID: Int64
        var ending = false
    }

    struct RelayedPermission: Codable, Sendable, Equatable {
        var localRequestID: Int64
        var daemon: DaemonID
        var remoteRequestID: Int64
        var homeChatID: Int64
    }

    struct PendingReplay: Codable, Sendable, Equatable {
        var chatID: Int64
        var daemon: DaemonID?
    }

    struct MachineTask: Codable, Sendable, Equatable {
        var daemon: DaemonID
        var homeProjectID: Int64
        var memberProjectID: Int64
        var taskID: Int64
        var title: String
        var originChatID: Int64
        var machineName: String
        var projectName: String
        var lastState: String?
        var createdAt: Date
    }

    var links: [GuestLink] = []
    var relays: [RelayedPermission] = []
    var replays: [PendingReplay] = []
    var homeSessionEnds: [Int64] = []
    var machineTasks: [MachineTask] = []
}

struct GuestCommanderStore {
    let url: URL

    func load() -> GuestCommanderState {
        guard let data = try? Data(contentsOf: url) else { return GuestCommanderState() }
        return (try? JSONDecoder.guestState.decode(GuestCommanderState.self, from: data)) ?? GuestCommanderState()
    }

    func save(_ state: GuestCommanderState) {
        guard let data = try? JSONEncoder.guestState.encode(state) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}

private extension JSONEncoder {
    static var guestState: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

private extension JSONDecoder {
    static var guestState: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
