import SaturnCore
import Foundation

struct ChatSendTarget: Hashable {
    let project: Int64
    let request: Int64?
    var draft: UUID? = nil
}

struct DeliveringSend: Identifiable, Hashable {
    let id: UUID
    let target: ChatSendTarget
    let message: PendingMessage
    let date: Date
}

extension DaemonWorkspace {
    func chatOwnerRole(in project: Project) -> RoleDefinition? {
        ownerRole(in: project)
    }

    func sendsDelivering(to target: ChatSendTarget?) -> [DeliveringSend] {
        guard let target else { return [] }
        return deliveringSends.filter { $0.target == target }
    }
}
