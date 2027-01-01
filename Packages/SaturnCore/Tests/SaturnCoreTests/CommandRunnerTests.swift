import Foundation
import Testing
@testable import SaturnCore

struct CommandGate {
    let directory: URL
    var script: String { "touch '\(directory.path)/reached'; while [ -d '\(directory.path)' ] && [ ! -e '\(directory.path)/open' ]; do sleep 0.05; done" }

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "saturn-gate-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    func waitUntilReached() async throws {
        try await waitUntil(timeout: .seconds(30)) { FileManager.default.fileExists(atPath: directory.appending(path: "reached").path) }
    }

    func open() throws {
        try Data().write(to: directory.appending(path: "open"))
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

@Suite struct CommandRunnerTests {
    let shell = URL(fileURLWithPath: "/bin/sh")

    @Test func capturesOutputErrorAndExitCode() async throws {
        let result = try await CommandRunner().run(shell, ["-c", "echo out; echo err >&2; exit 4"])

        #expect(result == CommandResult(exitCode: 4, standardOutput: "out\n", standardError: "err\n"))
        #expect(!result.succeeded)
    }

    @Test func drainsLargeOutputWithoutDeadlocking() async throws {
        let result = try await CommandRunner().run(shell, ["-c", "head -c 1000000 /dev/zero | tr '\\0' a; head -c 200000 /dev/zero | tr '\\0' b >&2"])

        #expect(result.standardOutput.count == 1_000_000)
        #expect(result.standardError.count == 200_000)
    }

    @Test func runsInDirectoryWithEnvironment() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "saturn-cwd-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let result = try await CommandRunner(environment: ["GREETING": "hi"]).run(shell, ["-c", "echo $GREETING; basename \"$PWD\""], in: directory)

        #expect(result.standardOutput == "hi\n\(directory.lastPathComponent)\n")
    }

    @Test func checkedRunThrowsWithStandardErrorAsMessage() async {
        await #expect {
            try await CommandRunner().runChecked(shell, ["-c", "echo 'fatal: nope' >&2; exit 1"])
        } throws: { error in
            (error as? CommandError)?.errorDescription == "fatal: nope"
        }
    }

    @Test func drainsBothStreamsWhileTheyFillAtTheSameTime() async throws {
        let script = "(head -c 1000000 /dev/zero | tr '\\0' a) & (head -c 1000000 /dev/zero | tr '\\0' b >&2) & wait; exit 3"
        let result = try await CommandRunner().run(shell, ["-c", script])

        #expect(result.exitCode == 3)
        #expect(result.standardOutput == String(repeating: "a", count: 1_000_000))
        #expect(result.standardError == String(repeating: "b", count: 1_000_000))
    }

    @Test func aMissingExecutableThrowsTheLaunchError() async {
        await #expect {
            try await CommandRunner().run(URL(fileURLWithPath: "/nonexistent/tool"), [])
        } throws: { error in
            let error = error as NSError
            return error.domain == NSCocoaErrorDomain && error.code == NSFileNoSuchFileError
        }
    }

    @Test func standardInputIsEmpty() async throws {
        let result = try await CommandRunner().run(shell, ["-c", "wc -c | tr -d ' '"])

        #expect(result.standardOutput == "0\n")
    }

    @Test func aCancelledCallerGetsMinusOneAndAllTheOutput() async throws {
        let gate = try CommandGate()
        defer { gate.remove() }
        let run = Task { try await CommandRunner().run(shell, ["-c", "\(gate.script); echo finished; exit 0"]) }
        try await gate.waitUntilReached()
        run.cancel()
        try gate.open()

        #expect(try await run.value == CommandResult(exitCode: -1, standardOutput: "finished\n", standardError: ""))
    }

    @Test func waitsForAGrandchildThatKeepsTheOutputOpen() async throws {
        let result = try await CommandRunner().run(shell, ["-c", "(sleep 1; echo late) & exit 5"])

        #expect(result == CommandResult(exitCode: 5, standardOutput: "late\n", standardError: ""))
    }
}
