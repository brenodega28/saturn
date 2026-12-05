public enum AgentLimits {
    public static let ceiling = 100

    public static func clamp(_ count: Int) -> Int {
        min(max(count, 1), ceiling)
    }
}
