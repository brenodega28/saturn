import Foundation

public enum AntigravityWindow: String, Codable, Sendable, Hashable {
    case fiveHour
    case weekly
}

public struct AntigravityQuota: Codable, Sendable, Hashable {
    public var group: String
    public var window: AntigravityWindow
    public var remaining: Double
    public var resetsAt: Date?

    public init(group: String, window: AntigravityWindow, remaining: Double, resetsAt: Date? = nil) {
        self.group = group
        self.window = window
        self.remaining = remaining
        self.resetsAt = resetsAt
    }
}

public struct AntigravityLimits: Codable, Sendable, Hashable {
    public var quotas: [AntigravityQuota]
    public var needsSignIn: Bool
    public var notInstalled: Bool

    public init(quotas: [AntigravityQuota] = [], needsSignIn: Bool = false, notInstalled: Bool = false) {
        self.quotas = quotas
        self.needsSignIn = needsSignIn
        self.notInstalled = notInstalled
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        quotas = try container.decode(.quotas, or: [])
        needsSignIn = try container.decode(.needsSignIn, or: false)
        notInstalled = try container.decode(.notInstalled, or: false)
    }

    public static let notInstalledLimits = AntigravityLimits(notInstalled: true)
    public static let signedOut = AntigravityLimits(needsSignIn: true)
}

public enum AntigravityUsageError: Error, Sendable, Equatable, LocalizedError {
    case timedOut
    case couldNotLaunch(String)

    public var errorDescription: String? {
        switch self {
        case .timedOut: "agy usage didn’t answer in time."
        case .couldNotLaunch(let message): "Couldn’t run agy usage: \(message)"
        }
    }
}

public enum AntigravityUsage {
    public static let timeout: Duration = .seconds(15)

    public static func parse(_ output: String) -> [AntigravityQuota] {
        output.split(whereSeparator: \.isNewline).compactMap { quota(fromLine: String($0)) }
    }

    static func quota(fromLine line: String) -> AntigravityQuota? {
        let columns = line.split(separator: "\t", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
        guard columns.count >= 3, !columns[0].isEmpty,
              let window = window(named: columns[1]),
              let remaining = percent(columns[2]) else { return nil }
        let resetsAt = columns.count > 3 && !columns[3].isEmpty ? PlanUsage.date(fromISO8601: columns[3]) : nil
        return AntigravityQuota(group: columns[0], window: window, remaining: remaining, resetsAt: resetsAt)
    }

    static func window(named name: String) -> AntigravityWindow? {
        let lower = name.lowercased()
        if lower.hasPrefix("five hour") || lower.hasPrefix("5 hour") || lower.hasPrefix("5h") { return .fiveHour }
        if lower.hasPrefix("weekly") || lower.hasPrefix("week") { return .weekly }
        return nil
    }

    static func percent(_ text: String) -> Double? {
        let number = text.hasSuffix("%") ? String(text.dropLast()) : text
        return Double(number.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 : nil }
    }

    public static func limits(from result: CommandResult) -> AntigravityLimits {
        guard result.succeeded, !result.standardOutput.trimmed.isEmpty else { return .signedOut }
        let quotas = parse(result.standardOutput)
        if quotas.isEmpty, mentionsSignIn(result.standardOutput + "\n" + result.standardError) { return .signedOut }
        return AntigravityLimits(quotas: quotas)
    }

    static func mentionsSignIn(_ text: String) -> Bool {
        let lower = text.lowercased()
        return ["login", "log in", "sign in", "signed in", "not authenticated"].contains { lower.contains($0) }
    }

    public static func fetch(agy: URL?, environment: [String: String], timeout: Duration = timeout) async throws -> AntigravityLimits {
        guard let agy, FileManager.default.isExecutableFile(atPath: agy.path) else { return .notInstalledLimits }
        let result = try await TimedCommand.run(agy, ["usage"], environment: environment, timeout: timeout)
        return limits(from: result)
    }
}

enum TimedCommand {
    static func run(_ executable: URL, _ arguments: [String], environment: [String: String], timeout: Duration) async throws -> CommandResult {
        let command: RunningCommand
        do {
            command = try RunningCommand(launching: executable, arguments, environment: environment)
        } catch {
            throw AntigravityUsageError.couldNotLaunch(error.localizedDescription)
        }
        return try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            Task.detached {
                try? await Task.sleep(for: timeout)
                guard once.resume(throwing: AntigravityUsageError.timedOut) else { return }
                kill(command.process.processIdentifier, SIGKILL)
            }
            Task.detached {
                once.resume(returning: await command.result(exitCode: command.exitCode()))
            }
        }
    }
}
