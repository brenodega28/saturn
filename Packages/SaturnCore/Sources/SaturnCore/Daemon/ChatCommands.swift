import Foundation

public enum ChatCommands {
    public struct Create: DaemonCommand {
        public static let name = "chat.create"
        public typealias Response = Chat
        public var projectID: Int64
        public var text: String
        public var attachments: [ChatAttachment]
        public var chatModel: String?
        public var chatEffort: ChatEffort?
        public init(projectID: Int64, text: String, attachments: [ChatAttachment] = [], chatModel: String? = nil, chatEffort: ChatEffort? = nil) {
            self.projectID = projectID
            self.text = text
            self.attachments = attachments
            self.chatModel = chatModel
            self.chatEffort = chatEffort
        }

        enum CodingKeys: String, CodingKey {
            case projectID, text, attachments, chatModel, chatEffort
            case leadModel, leadEffort
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            projectID = try container.decode(Int64.self, forKey: .projectID)
            text = try container.decode(String.self, forKey: .text)
            attachments = try container.decodeIfPresent([ChatAttachment].self, forKey: .attachments) ?? []
            chatModel = try container.decodeIfPresent(String.self, forKey: .chatModel) ?? container.decodeIfPresent(String.self, forKey: .leadModel)
            chatEffort = try container.decodeIfPresent(ChatEffort.self, forKey: .chatEffort) ?? container.decodeIfPresent(ChatEffort.self, forKey: .leadEffort)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(projectID, forKey: .projectID)
            try container.encode(text, forKey: .text)
            try container.encode(attachments, forKey: .attachments)
            try container.encodeIfPresent(chatModel, forKey: .chatModel)
            try container.encodeIfPresent(chatEffort, forKey: .chatEffort)
        }
    }

    public struct CreateEmpty: DaemonCommand {
        public static let name = "chat.createEmpty"
        public typealias Response = Chat
        public var projectID: Int64
        public var title: String
        public var body: String
        public init(projectID: Int64, title: String, body: String = "") {
            self.projectID = projectID
            self.title = title
            self.body = body
        }
    }

    public struct Send: DaemonCommand {
        public static let name = "chat.send"
        public var chatID: Int64
        public var text: String
        public var attachments: [ChatAttachment]
        public init(chatID: Int64, text: String, attachments: [ChatAttachment] = []) {
            self.chatID = chatID
            self.text = text
            self.attachments = attachments
        }
    }

    public struct Close: DaemonCommand {
        public static let name = "chat.close"
        public typealias Response = Chat
        public var chatID: Int64
        public var reason: RequestCloseReason
        public var withDependents: Bool
        public init(chatID: Int64, reason: RequestCloseReason, withDependents: Bool = false) {
            self.chatID = chatID
            self.reason = reason
            self.withDependents = withDependents
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            chatID = try container.decode(Int64.self, forKey: .chatID)
            reason = try container.decode(RequestCloseReason.self, forKey: .reason)
            withDependents = try container.decodeIfPresent(Bool.self, forKey: .withDependents) ?? false
        }
    }

    public struct Dependents: DaemonCommand {
        public static let name = "chat.dependents"
        public typealias Response = DependentTasks
        public var chatID: Int64
        public init(chatID: Int64) { self.chatID = chatID }
    }

    public struct DependentTasks: Codable, Sendable, Equatable {
        public struct Task: Codable, Sendable, Equatable {
            public var id: Int64
            public var title: String
            public init(id: Int64, title: String) {
                self.id = id
                self.title = title
            }
        }
        public var dependents: [Task]
        public init(dependents: [Task]) { self.dependents = dependents }
    }

    public struct ReviewSpec: DaemonCommand {
        public static let name = "chat.reviewSpec"
        public typealias Response = SpecReviewStatus
        public var chatID: Int64
        public var draftID: String?
        public init(chatID: Int64, draftID: String? = nil) {
            self.chatID = chatID
            self.draftID = draftID
        }
    }

    public struct ApproveSpec: DaemonCommand {
        public static let name = "chat.approveSpec"
        public typealias Response = Int64
        public var chatID: Int64
        public var draftID: String?
        public init(chatID: Int64, draftID: String? = nil) {
            self.chatID = chatID
            self.draftID = draftID
        }
    }

    public struct DenySpec: DaemonCommand {
        public static let name = "chat.denySpec"
        public var chatID: Int64
        public var draftID: String?
        public init(chatID: Int64, draftID: String? = nil) {
            self.chatID = chatID
            self.draftID = draftID
        }
    }

    public struct UpdateSpecWorker: DaemonCommand {
        public static let name = "chat.updateSpecWorker"
        public typealias Response = SpecDraftInfo
        public var chatID: Int64
        public var draftID: String?
        public var taskKey: String?
        public var index: Int
        public var role: String?
        public var model: String?
        public init(chatID: Int64, draftID: String? = nil, taskKey: String? = nil, index: Int, role: String? = nil, model: String? = nil) {
            self.chatID = chatID
            self.draftID = draftID
            self.taskKey = taskKey
            self.index = index
            self.role = role
            self.model = model
        }
    }

    public struct StopTask: DaemonCommand {
        public static let name = "chat.stopTask"
        public typealias Response = TaskStopped
        public var chatID: Int64
        public init(chatID: Int64) { self.chatID = chatID }
    }

    public struct TaskStopped: Codable, Sendable, Equatable {
        public var stoppedAt: Date
        public init(stoppedAt: Date) { self.stoppedAt = stoppedAt }
    }

    public struct NewMainChat: DaemonCommand {
        public static let name = "chat.newMainChat"
        public typealias Response = Chat
        public var projectID: Int64
        public init(projectID: Int64) { self.projectID = projectID }
    }

    public struct MainChat: DaemonCommand {
        public static let name = "chat.mainChat"
        public typealias Response = Chat
        public var projectID: Int64
        public init(projectID: Int64) { self.projectID = projectID }
    }

    public struct GeneralChat: DaemonCommand {
        public static let name = "chat.generalChat"
        public static let legacyNames = ["chat.globalChat"]
        public typealias Response = Chat
        public init() {}
    }

    public struct NewGeneralChat: DaemonCommand {
        public static let name = "chat.newGeneralChat"
        public static let legacyNames = ["chat.newGlobalChat"]
        public typealias Response = Chat
        public init() {}
    }

    public struct Read: DaemonCommand {
        public static let name = "chat.read"
        public typealias Response = String
        public var request: ChatReadRequest
        public init(request: ChatReadRequest) { self.request = request }
    }

    public struct SetPeers: DaemonCommand {
        public static let name = "chat.setPeers"
        public var peers: [DaemonPeer]
        public init(peers: [DaemonPeer]) { self.peers = peers }
    }

    public struct AnswerRelay: DaemonCommand {
        public static let name = "chat.answerRelay"
        public var answer: RelayedChat
        public init(answer: RelayedChat) { self.answer = answer }
    }

    public struct Finish: DaemonCommand {
        public static let name = "chat.finish"
        public var chatID: Int64
        public init(chatID: Int64) { self.chatID = chatID }
    }

    public struct Reopen: DaemonCommand {
        public static let name = "chat.reopen"
        public var chatID: Int64
        public init(chatID: Int64) { self.chatID = chatID }
    }

    public struct Delete: DaemonCommand {
        public static let name = "chat.delete"
        public var chatID: Int64
        public var withDependents: Bool
        public init(chatID: Int64, withDependents: Bool = false) {
            self.chatID = chatID
            self.withDependents = withDependents
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            chatID = try container.decode(Int64.self, forKey: .chatID)
            withDependents = try container.decodeIfPresent(Bool.self, forKey: .withDependents) ?? false
        }
    }

    public struct Rename: DaemonCommand {
        public static let name = "chat.rename"
        public var chatID: Int64
        public var title: String
        public init(chatID: Int64, title: String) {
            self.chatID = chatID
            self.title = title
        }
    }

    public struct MarkViewed: DaemonCommand {
        public static let name = "chat.markViewed"
        public var chatID: Int64
        public init(chatID: Int64) { self.chatID = chatID }
    }

    public struct SetChatModel: DaemonCommand {
        public static let name = "chat.setModel"
        public static let legacyNames = ["chat.setLead"]
        public var chatID: Int64
        public var model: String?
        public var effort: ChatEffort?
        public init(chatID: Int64, model: String?, effort: ChatEffort?) {
            self.chatID = chatID
            self.model = model
            self.effort = effort
        }
    }

    public struct SetPlanOptions: DaemonCommand {
        public static let name = "chat.setPlanOptions"
        public var chatID: Int64
        public var planMode: PlanMode?
        public var grillLevel: GrillLevel?
        public init(chatID: Int64, planMode: PlanMode? = nil, grillLevel: GrillLevel? = nil) {
            self.chatID = chatID
            self.planMode = planMode
            self.grillLevel = grillLevel
        }
    }

    public struct StartProposal: DaemonCommand {
        public static let name = "chat.startProposal"
        public typealias Response = Run
        public var messageID: Int64
        public init(messageID: Int64) { self.messageID = messageID }
    }

    public struct RejectProposal: DaemonCommand {
        public static let name = "chat.rejectProposal"
        public var messageID: Int64
        public init(messageID: Int64) { self.messageID = messageID }
    }

    public struct DismissProposal: DaemonCommand {
        public static let name = "chat.dismissProposal"
        public var messageID: Int64
        public init(messageID: Int64) { self.messageID = messageID }
    }

    public struct ApplySetupProposal: DaemonCommand {
        public static let name = "chat.applySetupProposal"
        public var messageID: Int64
        public init(messageID: Int64) { self.messageID = messageID }
    }

    public struct DismissSetupProposal: DaemonCommand {
        public static let name = "chat.dismissSetupProposal"
        public var messageID: Int64
        public init(messageID: Int64) { self.messageID = messageID }
    }

    public struct OpenOnboarding: DaemonCommand {
        public static let name = "chat.openOnboarding"
        public typealias Response = Chat
        public var projectID: Int64
        public init(projectID: Int64) { self.projectID = projectID }
    }

    public struct RerunOnboarding: DaemonCommand {
        public static let name = "chat.rerunOnboarding"
        public typealias Response = Chat
        public var chatID: Int64
        public init(chatID: Int64) { self.chatID = chatID }
    }

    public struct Clear: DaemonCommand {
        public static let name = "chat.clear"
        public typealias Response = Chat
        public var chatID: Int64
        public init(chatID: Int64) { self.chatID = chatID }
    }

    public struct ClearedHistory: DaemonCommand {
        public static let name = "chat.clearedHistory"
        public typealias Response = SaturnCore.ClearedHistory
        public var chatID: Int64
        public init(chatID: Int64) { self.chatID = chatID }
    }

    public struct RerateRepo: DaemonCommand {
        public static let name = "chat.rerateRepo"
        public var chatID: Int64
        public init(chatID: Int64) { self.chatID = chatID }

        enum CodingKeys: String, CodingKey { case chatID, taskId }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            chatID = try container.decodeIfPresent(Int64.self, forKey: .chatID) ?? container.decode(Int64.self, forKey: .taskId)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(chatID, forKey: .chatID)
        }
    }

    public struct Activity: DaemonCommand {
        public static let name = "chat.activity"
        public typealias Response = [TaskActivityLine]
        public var chatID: Int64
        public init(chatID: Int64) { self.chatID = chatID }
    }

    public struct StartFixChats: DaemonCommand {
        public static let name = "chat.startFixChats"
        public typealias Response = [Int64]
        public var ratingID: Int64
        public var fixIDs: [String]
        public init(ratingID: Int64, fixIDs: [String]) {
            self.ratingID = ratingID
            self.fixIDs = fixIDs
        }

        enum CodingKeys: String, CodingKey { case ratingID, fixIDs, ratingId, fixIds }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            ratingID = try container.decodeIfPresent(Int64.self, forKey: .ratingID) ?? container.decode(Int64.self, forKey: .ratingId)
            fixIDs = try container.decodeIfPresent([String].self, forKey: .fixIDs) ?? container.decode([String].self, forKey: .fixIds)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(ratingID, forKey: .ratingID)
            try container.encode(fixIDs, forKey: .fixIDs)
        }
    }

    public struct RepoRating: DaemonCommand {
        public static let name = "chat.repoRating"
        public typealias Response = RepoRatingDetail
        public var ratingID: Int64
        public init(ratingID: Int64) { self.ratingID = ratingID }

        enum CodingKeys: String, CodingKey { case ratingID, ratingId }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            ratingID = try container.decodeIfPresent(Int64.self, forKey: .ratingID) ?? container.decode(Int64.self, forKey: .ratingId)
        }

        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(ratingID, forKey: .ratingID)
        }
    }

    public struct PostNotice: DaemonCommand {
        public static let name = "chat.postNotice"
        public var request: ChatRequest
        public init(request: ChatRequest) { self.request = request }
    }
}
