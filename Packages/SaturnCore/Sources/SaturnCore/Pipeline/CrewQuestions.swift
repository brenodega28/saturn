import Foundation

enum StatusOnlyQuestion {
    static let answer = "Saturn (not the user): no answer needed — carry on and finish your task."

    private static var patterns: [Regex<Substring>] { [
        /\bno\s+(?:further\s+)?(?:action|answer|response|reply|input|decision)s?\s+(?:is\s+|are\s+)?(?:needed|required|necessary)\b/,
        /\b(?:action|answer|response|reply|input)s?\s+(?:is\s+|are\s+)?not\s+(?:needed|required|necessary)\b/,
        /\bno\s+need\s+to\s+(?:answer|respond|reply|act)\b/,
        /\bnothing\s+(?:is\s+)?(?:needed|required)\s+from\s+you\b/,
    ] }

    static func matches(_ question: String, questions: [HumanQuestion] = []) -> Bool {
        guard questions.allSatisfy({ $0.options.isEmpty }) else { return false }
        let text = ([question] + questions.map(\.question)).joined(separator: "\n").lowercased()
        guard !text.contains("?") else { return false }
        return patterns.contains { text.contains($0) }
    }
}

extension AgentRunDriver {
    func waitsOnBackgroundWork(_ agent: Agent) -> Bool {
        guard agent.runId != nil, [.builder, .checker].contains(agent.kind), let id = agent.id else { return false }
        return results[id] == nil && verdicts[id] == nil
    }

    func remindOwnerLater(of question: RelayedQuestion) {
        let delay = questionReminderDelay
        let token = UUID()
        questionReminders[question.agentId] = token
        Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard let self, self.questionReminders[question.agentId] == token else { return }
            self.questionReminders[question.agentId] = nil
            guard self.awaitingOwner.contains(question.agentId) else { return }
            self.remindOwner(of: question)
        }
    }

    private func remindOwner(of question: RelayedQuestion) {
        guard let run = try? runtime.database.run(id: question.runId),
              let owner = try? runtime.database.chatOwner(taskId: run.taskId),
              let session = runtime.session(for: owner) else { return }
        session.send(Self.questionReminder(for: question, after: questionReminderDelay))
    }

    static func questionReminder(for question: RelayedQuestion, after delay: Duration) -> String {
        let asked = ([question.body] + question.questions.map(\.question)).filter { !$0.isEmpty }.joined(separator: "\n")
        return """
            Reminder from Saturn (not the user): \(question.agentName) asked you this \(BackgroundWait.describe(delay)) ago and is still waiting for your answer:
            \(asked)

            Answer now with `\(HandoffTool.messageAgent.qualifiedName)`, from the code, the spec or a sensible default. Ask the user with `\(HandoffTool.askHuman.qualifiedName)` only if nobody else can answer, and say exactly what you need.
            """
    }
}
