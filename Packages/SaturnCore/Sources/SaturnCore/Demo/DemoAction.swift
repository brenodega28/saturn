#if DEBUG
import Foundation

public enum DemoDestination: Hashable, Sendable {
    case commander(projectID: Int64)
    case spec(chatID: Int64, draftID: String?)
    case task(chatID: Int64)
}

public enum DemoCard: Hashable, Sendable {
    case spec(chatID: Int64, draftID: String?)
    case question(requestID: Int64, reply: String)
    case permission(messageID: Int64)
    case setupProposal(messageID: Int64)
    case runProposal(messageID: Int64)
    case gate(runID: Int64, holdKey: Int64?)
    case finalApproval(runID: Int64, holdKey: Int64?)
    case loopLimit(runID: Int64, holdKey: Int64?)
    case failedStep(runID: Int64, holdKey: Int64?)

    public var isFinalApproval: Bool {
        if case .finalApproval = self { return true }
        return false
    }
}

public enum DemoAction: Hashable, Sendable {
    case createRepo
    case addProject
    case navigate(DemoDestination)
    case type(String, perCharacter: Duration)
    case send(String)
    case approve(DemoCard)
    case answer(requestID: Int64, reply: String)
    case wait(Duration)
    case finish
    case fail(String)
}
#endif
