import Foundation

public enum ContextRollover {
    public static let defaultChatOwnerLimit = 150_000
    public static let defaultBuilderReworkLimit = 100_000

    public static func handoffTurn(
        transcript: Transcript,
        currentTurn: AgentTurn,
        previousTokens: Int,
        maxHistoryChars: Int = 8_000
    ) -> AgentTurn {
        let exchanges = ProviderFailover.recentExchanges(
            from: transcript,
            excludingLastUserText: currentTurn.text,
            maxChars: maxHistoryChars
        )
        guard !exchanges.isEmpty else { return currentTurn }
        let note = """
        Saturn note (not written by the user): Saturn started a fresh session to keep context lean (previous context reached \(tokenLabel(previousTokens))). Recent conversation for continuity (use `\(HandoffTool.listTasks.qualifiedName)` or `\(HandoffTool.readChat.qualifiedName)` if you need older task details):

        \(exchanges)

        ---
        Continue helping with the latest message below:

        \(currentTurn.text)
        """
        return AgentTurn(note, images: currentTurn.images, messageId: currentTurn.messageId, isReplay: currentTurn.isReplay)
    }

    public static func summary(previousTokens: Int) -> String {
        "Started a fresh session to keep context lean (was \(tokenLabel(previousTokens)) tokens)."
    }

    static func tokenLabel(_ tokens: Int) -> String {
        "\(max(1, tokens / 1_000))k"
    }
}
