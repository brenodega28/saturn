#if DEBUG
import Foundation

public enum DemoScript {
    public static let prompt = """
    Build a tiny single-page todo web app: one index.html with inline CSS and JavaScript, where I can add a todo, tick it done and delete it, \
    and the list survives a reload through localStorage. Keep it small and dependency-free. \
    Don’t ask me any questions: draft the spec straight away and pick sensible defaults yourself.
    """
    public static let typingDelayPerCharacter: Duration = .milliseconds(28)
    public static let specDwell: Duration = .seconds(5)
    public static let minimumSpecDwell: Duration = .seconds(4)
    public static let defaultTimeout: Duration = .seconds(45 * 60)
    public static let pollInterval: Duration = .seconds(1)
    public static let repoFolderName = "Saturn Demo"

    public static func repoName(at date: Date) -> String {
        "todo-app-\(timestamp(date, format: "yyyyMMdd-HHmmss"))"
    }

    public static func movieName(at date: Date) -> String {
        "Saturn Demo \(timestamp(date, format: "yyyy-MM-dd HH.mm")).mp4"
    }

    private static func timestamp(_ date: Date, format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
}
#endif
