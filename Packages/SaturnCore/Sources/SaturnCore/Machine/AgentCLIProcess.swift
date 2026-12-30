import Foundation
import Synchronization

enum AgentCLIProcess {
    static let drainGrace: Duration = .seconds(2)

    static func run(_ executable: URL, _ arguments: [String], environment: [String: String], timeout: Duration) async throws -> CommandResult {
        let run = Run(executable: executable, arguments: arguments, environment: environment)
        return try await withCheckedThrowingContinuation { continuation in
            run.start(continuation, timeout: timeout)
        }
    }

    private final class Run: @unchecked Sendable {
        private struct Collected {
            var output = Data()
            var error = Data()
            var openStreams = 2
            var exitCode: Int32?
            var continuation: CheckedContinuation<CommandResult, any Error>?
        }

        private let process = Process()
        private let output = Pipe()
        private let error = Pipe()
        private let state = Mutex(Collected())

        init(executable: URL, arguments: [String], environment: [String: String]) {
            process.executableURL = executable
            process.arguments = arguments
            process.environment = environment
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = output
            process.standardError = error
        }

        func start(_ continuation: CheckedContinuation<CommandResult, any Error>, timeout: Duration) {
            state.withLock { $0.continuation = continuation }
            output.fileHandleForReading.readabilityHandler = { [self] handle in receive(handle.availableData, isError: false) }
            error.fileHandleForReading.readabilityHandler = { [self] handle in receive(handle.availableData, isError: true) }
            process.terminationHandler = { [self] process in exited(process.terminationStatus) }
            do {
                try process.run()
            } catch {
                stopReading()
                fail(AntigravityUsageError.couldNotLaunch(error.localizedDescription))
                return
            }
            let processID = process.processIdentifier
            Task { [self] in
                try? await Task.sleep(for: timeout)
                if fail(AntigravityUsageError.timedOut) { Darwin.kill(processID, SIGKILL) }
            }
        }

        private func receive(_ data: Data, isError: Bool) {
            let finished = state.withLock { collected in
                if data.isEmpty {
                    collected.openStreams -= 1
                } else if isError {
                    collected.error.append(data)
                } else {
                    collected.output.append(data)
                }
                return collected.openStreams <= 0
            }
            if data.isEmpty { (isError ? error : output).fileHandleForReading.readabilityHandler = nil }
            if finished { finish(force: false) }
        }

        private func exited(_ code: Int32) {
            state.withLock { $0.exitCode = code }
            finish(force: false)
            Task { [self] in
                try? await Task.sleep(for: drainGrace)
                stopReading()
                finish(force: true)
            }
        }

        private func finish(force: Bool) {
            let ready = state.withLock { collected -> (CheckedContinuation<CommandResult, any Error>, CommandResult)? in
                guard let code = collected.exitCode, force || collected.openStreams <= 0,
                      let continuation = collected.continuation else { return nil }
                collected.continuation = nil
                let result = CommandResult(
                    exitCode: code,
                    standardOutput: String(decoding: collected.output, as: UTF8.self),
                    standardError: String(decoding: collected.error, as: UTF8.self)
                )
                return (continuation, result)
            }
            guard let (continuation, result) = ready else { return }
            stopReading()
            continuation.resume(returning: result)
        }

        @discardableResult
        private func fail(_ failure: AntigravityUsageError) -> Bool {
            let continuation = state.withLock { collected in
                defer { collected.continuation = nil }
                return collected.continuation
            }
            guard let continuation else { return false }
            stopReading()
            continuation.resume(throwing: failure)
            return true
        }

        private func stopReading() {
            output.fileHandleForReading.readabilityHandler = nil
            error.fileHandleForReading.readabilityHandler = nil
        }
    }
}
