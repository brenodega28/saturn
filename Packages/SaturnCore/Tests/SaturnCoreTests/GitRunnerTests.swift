import Foundation
import Testing
@testable import SaturnCore

@Suite struct GitRunnerTests {
    let directory = FileManager.default.temporaryDirectory.path

    func git(_ arguments: [String], input: String = "") async -> String? {
        await GitRunner.live.runAsync(arguments, input, directory)
    }

    func shellAlias(_ script: String) -> [String] {
        ["-c", "alias.pin=!\(script)", "pin"]
    }

    @Test func passesTheInputAndReturnsTheOutput() async {
        #expect(await git(["hash-object", "--stdin"], input: "hello\n") == "ce013625030ba8dba906f756967f9e9ca394464a\n")
    }

    @Test func gitSeesTheEnvironmentAndTheUsersHome() async {
        let environment = ProcessInfo.processInfo.environment
        let home = environment["HOME", default: ""]
        #expect(!home.isEmpty)
        #expect(await git(shellAlias("echo \"$HOME|$USER\"")) == "\(home)|\(environment["USER", default: ""])\n")
    }

    @Test func passesInputLargerThanAPipe() async {
        let input = String(repeating: "a", count: 1_000_000)
        #expect(await git(shellAlias("wc -c | tr -d ' '"), input: input) == "1000000\n")
    }

    @Test func exitCodesZeroAndOneAreAnswers() async {
        #expect(await git(shellAlias("echo zero; exit 0")) == "zero\n")
        #expect(await git(shellAlias("echo one; exit 1")) == "one\n")
        #expect(await git(shellAlias("echo two; exit 2")) == nil)
    }

    @Test func aLaunchFailureIsNil() async {
        #expect(await git([String(repeating: "a", count: 3_000_000)]) == nil)
    }

    @Test func drainsBothStreamsWhileTheyFillAtTheSameTime() async {
        let script = "(head -c 1000000 /dev/zero | tr '\\0' a) & (head -c 1000000 /dev/zero >&2) & wait"
        #expect(await git(shellAlias(script)) == String(repeating: "a", count: 1_000_000))
    }

    @Test func aChildThatIgnoresItsInputStillAnswers() async throws {
        signal(SIGPIPE, SIG_IGN)
        let output = try #require(await git(["--version"], input: String(repeating: "a", count: 1_000_000)))
        #expect(output.hasPrefix("git version"))
    }

    @Test func onlyTheOutputIsWaitedFor() async {
        let clock = ContinuousClock()
        let started = clock.now
        #expect(await git(shellAlias("(exec >/dev/null; sleep 20) & echo done")) == "done\n")
        #expect(clock.now - started < .seconds(15))
    }

    @Test func aCancelledCallerGetsNil() async throws {
        let gate = try CommandGate()
        defer { gate.remove() }
        let run = Task { await git(shellAlias("\(gate.script); echo done")) }
        try await gate.waitUntilReached()
        run.cancel()
        try gate.open()
        #expect(await run.value == nil)
    }
}
