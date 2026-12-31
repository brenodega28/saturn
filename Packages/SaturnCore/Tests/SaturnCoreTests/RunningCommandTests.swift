import Foundation
import Testing
@testable import SaturnCore

final class HeldResources: @unchecked Sendable {
    weak var process: Process?
    weak var output: FileHandle?
    weak var errors: FileHandle?
    weak var input: FileHandle?

    init(_ command: RunningCommand) {
        process = command.process
        output = (command.process.standardOutput as? Pipe)?.fileHandleForReading
        errors = (command.process.standardError as? Pipe)?.fileHandleForReading
        input = (command.process.standardInput as? Pipe)?.fileHandleForWriting
    }

    var isHeld: Bool { process != nil || output != nil || errors != nil || input != nil }
}

@Suite struct RunningCommandTests {
    func finish(_ script: String, input: Data? = nil, cancelled: Bool = false) async throws -> HeldResources {
        let run = Task {
            if cancelled { withUnsafeCurrentTask { $0?.cancel() } }
            let command = try RunningCommand(launching: URL(fileURLWithPath: "/bin/sh"), ["-c", script], input: input)
            let held = HeldResources(command)
            #expect(held.isHeld)
            _ = await command.result(exitCode: command.exitCode())
            return held
        }
        return try await run.value
    }

    @Test(arguments: [
        ("echo out; echo err >&2; exit 3", nil, false),
        ("head -c 300000 /dev/zero; head -c 300000 /dev/zero >&2", nil, false),
        ("cat", Data(count: 300_000), false),
        ("exit 0", Data(count: 300_000), false),
        ("sleep 0.2; echo late", nil, true),
        ("(sleep 0.2; echo late) & exit 1", nil, false),
    ] as [(String, Data?, Bool)])
    func aFinishedCommandReleasesItsProcessAndPipes(script: String, input: Data?, cancelled: Bool) async throws {
        let held = try await finish(script, input: input, cancelled: cancelled)
        try await waitUntil { !held.isHeld }
    }
}
