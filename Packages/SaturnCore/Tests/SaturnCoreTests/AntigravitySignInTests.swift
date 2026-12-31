import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite struct AntigravitySignInTests {
    func signIn(_ script: String, timeout: Duration = .seconds(30), during: (URL, Task<DaemonEnvironment, Error>) async throws -> Void = { _, _ in }) async throws -> String? {
        let bin = try FakeTools.make([
            "git": "echo 'git version 2.50.1'",
            "agy": "[ \"$1 $2\" = 'login ' ] || exit 1\n\(script)",
        ])
        defer { try? FileManager.default.removeItem(at: bin) }
        return try await signIn(with: bin, timeout: timeout, during: during)
    }

    func signIn(with bin: URL, timeout: Duration = .seconds(30), during: (URL, Task<DaemonEnvironment, Error>) async throws -> Void = { _, _ in }) async throws -> String? {
        let data = DaemonTestPaths.shortDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let host = try await SaturnHost.start(
            paths: AppPaths(root: data),
            secrets: InMemorySecretStore(),
            options: HostOptions(
                agyExecutable: bin.appending(path: "agy"),
                processEnvironment: ["FAKE_DIR": bin.path, "PATH": "\(bin.path):/usr/bin:/bin"],
                listens: false,
                runsBackgroundLoops: false,
                claudeLimits: { .signedOut },
                antigravityLimits: { .notInstalledLimits },
                skipsInitialEnvironmentCheck: true
            )
        )
        let attempt = Task { try await host.signInAntigravity(timeout: timeout) }
        try await during(bin, attempt)
        let outcome = await attempt.result
        await host.stop()
        do {
            _ = try outcome.get()
            return nil
        } catch {
            return (error as? CommandFailure)?.message ?? "\(error)"
        }
    }

    @Test func aTimeoutTerminatesTheSignInAndSaysSo() async throws {
        var ending: String?
        let message = try await signIn("trap 'echo TERM > \"$FAKE_DIR/ending\"; exit 0' TERM\nwhile [ -d \"$FAKE_DIR\" ]; do sleep 0.05; done", timeout: .seconds(6)) { bin, attempt in
            _ = await attempt.result
            ending = try? String(contentsOf: bin.appending(path: "ending"), encoding: .utf8)
        }
        #expect(message == "Antigravity sign-in timed out. Try again and complete sign-in in your browser.")
        #expect(ending == "TERM\n")
    }

    @Test func aFailureReportsBothStreams() async throws {
        #expect(try await signIn("echo out; echo err >&2; exit 4") == "err\n\nout")
        #expect(try await signIn("exit 4") == "Antigravity sign-in failed (exit code 4).")
    }

    @Test func largeOutputOnBothStreamsIsDrained() async throws {
        let message = try await signIn("(head -c 300000 /dev/zero | tr '\\0' a) & (head -c 300000 /dev/zero | tr '\\0' b >&2) & wait\nexit 1")
        #expect(message == String(repeating: "b", count: 300_000) + "\n" + String(repeating: "a", count: 300_000))
    }

    @Test func aLaunchFailureNamesAntigravity() async throws {
        let bin = try FakeTools.make(["git": "echo 'git version 2.50.1'", "agy": ""])
        defer { try? FileManager.default.removeItem(at: bin) }
        try "#!/nonexistent/interpreter\n".write(to: bin.appending(path: "agy"), atomically: false, encoding: .utf8)
        let message = try #require(try await signIn(with: bin))
        #expect(message.hasPrefix("Couldn’t run Antigravity: "))
        #expect(message.count > "Couldn’t run Antigravity: ".count)
    }

    @Test func aProgramLeftRunningAfterSignInIsNotATimeout() async throws {
        #expect(try await signIn("sleep 8 &\nexit 0", timeout: .seconds(6)) == nil)
    }

    @Test func aCancelledSignInIsNotTimedOutAndReportsMinusOne() async throws {
        let gate = try CommandGate()
        defer { gate.remove() }
        let message = try await signIn(gate.script, timeout: .seconds(6)) { _, attempt in
            try await gate.waitUntilReached()
            attempt.cancel()
            try await Task.sleep(for: .seconds(7))
            try gate.open()
        }
        #expect(message == "Antigravity sign-in failed (exit code -1).")
    }
}
