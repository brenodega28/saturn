import Foundation

public struct AgentTurn: Sendable, Hashable {
    public var text: String
    public var images: [ChatAttachment]
    public var messageId: Int64?
    public var isReplay: Bool

    public init(_ text: String, images: [ChatAttachment] = [], messageId: Int64? = nil, isReplay: Bool = false) {
        self.text = text
        self.images = images
        self.messageId = messageId
        self.isReplay = isReplay
    }

    static func joining(_ turns: [AgentTurn]) -> AgentTurn {
        AgentTurn(
            turns.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n"),
            images: turns.flatMap(\.images)
        )
    }
}
