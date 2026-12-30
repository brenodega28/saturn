import Foundation
import Synchronization

public struct ExplorerModel: Sendable {
    public struct Launch: Sendable {
        public var executable: URL
        public var environment: [String: String]

        public init(executable: URL, environment: [String: String]) {
            self.executable = executable
            self.environment = environment
        }
    }

    typealias Activity = @Sendable (ExplorerActivity) async -> Void

    public static let readOnlyTools = ["Read", "Grep", "Glob"]

    public var launch: Launch
    public var model: String
    public var timeout: Duration

    public init(launch: Launch, model: String, timeout: Duration = .seconds(1200)) {
        self.launch = launch
        self.model = model
        self.timeout = timeout
    }

    static func arguments(prompt: String, model: String) -> [String] {
        let tools = readOnlyTools.joined(separator: ",")
        return [
            "-p", prompt,
            "--model", model,
            "--output-format", "stream-json",
            "--verbose",
            "--tools", tools,
            "--allowedTools", tools,
            "--permission-mode", "default",
            "--no-session-persistence",
            "--setting-sources", "",
            "--strict-mcp-config",
        ]
    }

    func ask<Reply: Decodable>(
        _ prompt: String, in directory: URL, as type: Reply.Type, activity: @escaping Activity = { _ in }
    ) async throws -> Reply {
        let output = try await run(prompt, in: directory, activity: activity)
        let result = ExplorerStream.result(in: output.standardOutput)
        guard output.exitCode == 0, result?.isError != true else {
            throw ExplorerError.modelFailed(Self.failure(output, result: result))
        }
        guard let result else { throw ExplorerError.badReply("The model ended without a reply.") }
        return try Self.decode(Reply.self, from: result.text)
    }

    private func run(_ prompt: String, in directory: URL, activity: @escaping Activity) async throws -> CommandResult {
        let (stream, continuation) = AsyncStream.makeStream(of: ExplorerActivity.self)
        let relay = Task {
            for await entry in stream { await activity(entry) }
        }
        defer { continuation.finish() }
        let output = try await ExplorerProcess.run(
            launch.executable, Self.arguments(prompt: prompt, model: model), environment: launch.environment, in: directory, timeout: timeout
        ) { line in
            for entry in ExplorerStream.activities(in: line, at: Date()) { continuation.yield(entry) }
        }
        continuation.finish()
        await relay.value
        return output
    }

    static func failure(_ output: CommandResult, result: ExplorerStream.Result?) -> String {
        let errors = output.standardError.trimmingCharacters(in: .whitespacesAndNewlines)
        let reported = result?.isError == true ? result?.text.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" : ""
        let detail = errors.isEmpty ? reported : errors
        guard !detail.isEmpty else { return "claude exited with code \(output.exitCode)." }
        return "claude failed: \(detail.prefix(400))"
    }

    static func decode<Reply: Decodable>(_ type: Reply.Type, from reply: String) throws -> Reply {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end else {
            throw ExplorerError.badReply("The model’s reply had no JSON object.")
        }
        do {
            return try JSONDecoder().decode(Reply.self, from: Data(reply[start...end].utf8))
        } catch {
            throw ExplorerError.badReply("The model’s reply wasn’t the expected JSON: \(error.localizedDescription)")
        }
    }
}

enum ExplorerProcess {
    static func run(
        _ executable: URL, _ arguments: [String], environment: [String: String], in directory: URL, timeout: Duration,
        onLine: @escaping @Sendable (Substring) -> Void = { _ in }
    ) async throws -> CommandResult {
        let handle = Handle()
        return try await withTaskCancellationHandler {
            try await handle.start(executable, arguments, environment: environment, in: directory, timeout: timeout, onLine: onLine)
        } onCancel: {
            handle.cancel()
        }
    }

    final class Handle: Sendable {
        private struct State {
            var process: Process?
            var cancelled = false
            var timedOut = false
        }

        private let state = Mutex(State())

        func start(
            _ executable: URL, _ arguments: [String], environment: [String: String], in directory: URL, timeout: Duration,
            onLine: @escaping @Sendable (Substring) -> Void
        ) async throws -> CommandResult {
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = environment
            process.currentDirectoryURL = directory
            process.standardInput = FileHandle.nullDevice
            let output = Collector(onLine: onLine)
            let errors = Collector()
            process.standardOutput = output.pipe
            process.standardError = errors.pipe
            let exit = AsyncStream<Int32> { continuation in
                process.terminationHandler = { finished in
                    continuation.yield(finished.terminationStatus)
                    continuation.finish()
                }
            }
            try state.withLock { state in
                guard !state.cancelled else { throw CancellationError() }
                try process.run()
                state.process = process
            }
            let watchdog = Task.detached { [weak self] in
                try? await Task.sleep(for: timeout)
                guard !Task.isCancelled else { return }
                self?.expire()
            }
            defer { watchdog.cancel() }
            var status: Int32 = -1
            for await code in exit { status = code }
            let ending = state.withLock { ($0.cancelled, $0.timedOut) }
            if ending.0 { throw CancellationError() }
            if ending.1 { throw ExplorerError.modelFailed("claude took longer than \(timeout) and was stopped.") }
            await output.waitForEnd(grace: .seconds(5))
            await errors.waitForEnd(grace: .seconds(1))
            return CommandResult(exitCode: status, standardOutput: output.text, standardError: errors.text)
        }

        func cancel() {
            state.withLock { state in
                state.cancelled = true
                state.process?.terminate()
            }
        }

        private func expire() {
            state.withLock { state in
                state.timedOut = true
                state.process?.terminate()
            }
        }
    }

    final class Collector: Sendable {
        private struct State {
            var data = Data()
            var pending = Data()
            var ended = false
        }

        private final class Buffer: Sendable {
            let state = Mutex(State())
        }

        let pipe = Pipe()
        private let storage = Buffer()

        init(onLine: @escaping @Sendable (Substring) -> Void = { _ in }) {
            pipe.fileHandleForReading.readabilityHandler = { [storage] handle in
                let chunk = handle.availableData
                let lines = storage.state.withLock { state in
                    if chunk.isEmpty {
                        state.ended = true
                        handle.readabilityHandler = nil
                        defer { state.pending = Data() }
                        return Self.lines(in: state.pending)
                    }
                    state.data.append(chunk)
                    state.pending.append(chunk)
                    guard let newline = state.pending.lastIndex(of: UInt8(ascii: "\n")) else { return [] }
                    let complete = state.pending[..<newline]
                    state.pending = Data(state.pending[state.pending.index(after: newline)...])
                    return Self.lines(in: complete)
                }
                lines.forEach(onLine)
            }
        }

        private static func lines(in data: Data) -> [Substring] {
            String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        }

        var text: String { storage.state.withLock { String(decoding: $0.data, as: UTF8.self) } }

        func waitForEnd(grace: Duration) async {
            let deadline = ContinuousClock.now + grace
            while !storage.state.withLock({ $0.ended }), ContinuousClock.now < deadline {
                try? await Task.sleep(for: .milliseconds(10))
            }
        }
    }
}
