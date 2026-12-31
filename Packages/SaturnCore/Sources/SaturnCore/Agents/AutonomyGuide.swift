public enum AutonomyGuide {
    public static let objective = "Your objective is to understand the task and get it done. Settle what is unclear yourself first: look in the code, the docs, the specs and the chat history, then pick a sensible default and record the assumption in the spec or your reply."

    public static let askOnlyWhen = "Ask the user with ask_human only for a product decision with materially different outcomes that the code and the conversation can't settle, a destructive or irreversible action, or access or credentials only the user has. Group everything you still need in one ask_human call."

    public static let escalation = "When something fails, find the cause and try different fixes before you escalate. An escalation says what you tried and exactly what you need."

    public static let neverAskAboutMerges = "Never message or ask the user about waits, queue order or merge conflicts."
}
