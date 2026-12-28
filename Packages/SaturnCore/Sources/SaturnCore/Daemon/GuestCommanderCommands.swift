import Foundation

extension ChatCommands {
    public struct SetMachine: DaemonCommand {
        public static let name = "chat.setMachine"
        public var chatID: Int64
        public var daemonID: DaemonID?
        public init(chatID: Int64, daemonID: DaemonID?) {
            self.chatID = chatID
            self.daemonID = daemonID
        }
    }
}

public struct GuestHistoryEntry: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case user
        case agent
    }

    public var kind: Kind
    public var text: String
    public var createdAt: Date

    public init(kind: Kind, text: String, createdAt: Date) {
        self.kind = kind
        self.text = text
        self.createdAt = createdAt
    }
}

public struct GuestEvent: Codable, Sendable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case reply
        case activity
        case permission
        case turnEnded
        case failed
    }

    public var kind: Kind
    public var text: String
    public var title: String?
    public var requestID: Int64?
    public var capability: PermissionCapability?
    public var createdAt: Date

    public init(kind: Kind, text: String = "", title: String? = nil, requestID: Int64? = nil, capability: PermissionCapability? = nil, createdAt: Date = .now) {
        self.kind = kind
        self.text = text
        self.title = title
        self.requestID = requestID
        self.capability = capability
        self.createdAt = createdAt
    }
}

public enum FleetOwnerCommands {
    public struct Turn: DaemonCommand {
        public static let name = "fleet.ownerTurn"
        public var homeDaemon: DaemonID
        public var homeChatID: Int64
        public var memberProjectID: Int64
        public var text: String
        public var attachments: [ChatAttachment]
        public var history: [GuestHistoryEntry]
        public var homeName: String?
        public var chatTitle: String?
        public var chatModel: String?
        public var planMode: PlanMode?
        public var grillLevel: GrillLevel?

        public init(
            homeDaemon: DaemonID, homeChatID: Int64, memberProjectID: Int64, text: String, attachments: [ChatAttachment] = [],
            history: [GuestHistoryEntry] = [], homeName: String? = nil, chatTitle: String? = nil, chatModel: String? = nil,
            planMode: PlanMode? = nil, grillLevel: GrillLevel? = nil
        ) {
            self.homeDaemon = homeDaemon
            self.homeChatID = homeChatID
            self.memberProjectID = memberProjectID
            self.text = text
            self.attachments = attachments
            self.history = history
            self.homeName = homeName
            self.chatTitle = chatTitle
            self.chatModel = chatModel
            self.planMode = planMode
            self.grillLevel = grillLevel
        }
    }

    public struct Event: DaemonCommand {
        public static let name = "fleet.ownerEvent"
        public var homeChatID: Int64
        public var event: GuestEvent
        public init(homeChatID: Int64, event: GuestEvent) {
            self.homeChatID = homeChatID
            self.event = event
        }
    }

    public struct Permission: DaemonCommand {
        public static let name = "fleet.ownerPermission"
        public var homeChatID: Int64
        public var requestID: Int64
        public var decision: PermissionDecision
        public init(homeChatID: Int64, requestID: Int64, decision: PermissionDecision) {
            self.homeChatID = homeChatID
            self.requestID = requestID
            self.decision = decision
        }
    }

    public struct Tool: DaemonCommand {
        public static let name = "fleet.ownerTool"
        public typealias Response = String
        public var homeChatID: Int64
        public var tool: String
        public var arguments: JSONValue
        public init(homeChatID: Int64, tool: String, arguments: JSONValue) {
            self.homeChatID = homeChatID
            self.tool = tool
            self.arguments = arguments
        }
    }

    public struct End: DaemonCommand {
        public static let name = "fleet.ownerEnd"
        public var homeDaemon: DaemonID
        public var homeChatID: Int64
        public init(homeDaemon: DaemonID, homeChatID: Int64) {
            self.homeDaemon = homeDaemon
            self.homeChatID = homeChatID
        }
    }
}
