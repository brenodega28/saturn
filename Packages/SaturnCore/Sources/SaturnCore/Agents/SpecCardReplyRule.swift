import Foundation

struct SpecCardReplyRule {
    private var draftCalls: Set<String> = []
    private var cardIsLastStep = false

    var dropsAssistantText: Bool { cardIsLastStep }

    mutating func reset() {
        self = SpecCardReplyRule()
    }

    mutating func observe(_ event: ClaudeEvent) {
        switch event {
        case .toolCall(let call):
            if call.name == HandoffTool.draftSpec.qualifiedName {
                draftCalls.insert(call.id)
            } else {
                cardIsLastStep = false
            }
        case .toolResult(let result):
            if draftCalls.remove(result.toolUseID) != nil, !result.isError {
                cardIsLastStep = true
            }
        default:
            break
        }
    }
}
