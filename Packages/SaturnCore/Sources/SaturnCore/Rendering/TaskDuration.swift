import Foundation

public enum TaskDuration {
    public static func end(of chat: Chat) -> Date? {
        [chat.finishedAt, chat.closedAt].compactMap { $0 }.min()
    }

    public static func interval(of chat: Chat, now: Date) -> TimeInterval {
        max(0, (end(of: chat) ?? now).timeIntervalSince(chat.createdAt))
    }

    public static func label(_ interval: TimeInterval) -> String {
        let seconds = Int(max(0, interval))
        let minutes = seconds / 60 % 60
        let hours = seconds / 3600 % 24
        let days = seconds / 86400
        if days > 0 { return hours == 0 ? "\(days)d" : "\(days)d \(hours)h" }
        if seconds >= 3600 { return minutes == 0 ? "\(hours)h" : "\(hours)h \(minutes)m" }
        return seconds >= 60 ? "\(minutes)m" : "<1m"
    }
}
