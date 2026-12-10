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
        let child = TimedProcess(executable: executable, arguments: arguments, environment: environment)
        return try await withCheckedThrowingContinuation { continuation in
            let once = ResumeOnce(continuation)
            do {
                try child.start()
            } catch {
                once.resume(throwing: AntigravityUsageError.couldNotLaunch(error.localizedDescription))
                return
            }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout.seconds) {
                guard once.resume(throwing: AntigravityUsageError.timedOut) else { return }
                child.kill()
            }
            DispatchQueue.global(qos: .utility).async {
                once.resume(returning: child.collect())
            }
        }
    }
}

private final class TimedProcess: @unchecked Sendable {
    private let process = Process()
    private let output = Pipe()
    private let error = Pipe()

    init(executable: URL, arguments: [String], environment: [String: String]) {
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = error
    }

    func start() throws {
        try process.run()
    }

    func kill() {
        Darwin.kill(process.processIdentifier, SIGKILL)
    }

    func collect() -> CommandResult {
        let errorData = DataBox()
        let group = DispatchGroup()
        DispatchQueue.global(qos: .utility).async(group: group) { [error] in
            errorData.data = error.fileHandleForReading.readDataToEndOfFile()
        }
        let outputData = output.fileHandleForReading.readDataToEndOfFile()
        group.wait()
        process.waitUntilExit()
        return CommandResult(
            exitCode: process.terminationStatus,
            standardOutput: String(decoding: outputData, as: UTF8.self),
            standardError: String(decoding: errorData.data, as: UTF8.self)
        )
    }
}

private final class DataBox: @unchecked Sendable {
    var data = Data()
}

private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<CommandResult, Error>?

    init(_ continuation: CheckedContinuation<CommandResult, Error>) {
        self.continuation = continuation
    }

    @discardableResult
    func resume(returning result: CommandResult) -> Bool {
        take()?.resume(returning: result) != nil
    }

    @discardableResult
    func resume(throwing error: Error) -> Bool {
        take()?.resume(throwing: error) != nil
    }

    private func take() -> CheckedContinuation<CommandResult, Error>? {
        lock.withLock {
            defer { continuation = nil }
            return continuation
        }
    }
}

private extension Duration {
    var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
