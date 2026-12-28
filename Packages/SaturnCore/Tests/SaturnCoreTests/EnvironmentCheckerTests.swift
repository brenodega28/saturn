import Foundation
import Testing
@testable import SaturnCore

@Suite struct EnvironmentCheckerTests {
    @Test func reportsMissingToolsAndUnchosenProvider() async {
        let checker = EnvironmentChecker(
            locator: ToolLocator(searchDirectories: []),
            runner: CommandRunner(),
            secrets: InMemorySecretStore(),
            mode: nil
        )

        let report = await checker.check()

        #expect(report.git == .missing)
        #expect(report.claude == .missing)
        #expect(report.provider == .notChosen)
        #expect(!report.isReady)
    }

    @Test func nothingCountsUntilAModeIsChosen() async throws {
        let bin = try FakeTools.make([
            "git": "echo 'git version 2.50.1'",
            "claude": signedInClaude,
        ])
        defer { try? FileManager.default.removeItem(at: bin) }
        let checker = EnvironmentChecker(
            locator: ToolLocator(searchDirectories: [bin]),
            runner: CommandRunner(),
            secrets: InMemorySecretStore([.anthropicAPIKey: "sk-ant-test"]),
            mode: nil
        )

        let report = await checker.check()

        #expect(report.git.isOK && report.claude.isOK)
        #expect(report.provider == .notChosen)
        #expect(!report.isReady)
    }

    @Test func apiKeyModeNeedsAStoredKey() async throws {
        let bin = try FakeTools.make(["git": "echo 'git version 2.50.1'", "claude": signedInClaude])
        defer { try? FileManager.default.removeItem(at: bin) }
        let locator = ToolLocator(searchDirectories: [bin])

        let withoutKey = await EnvironmentChecker(locator: locator, runner: CommandRunner(), secrets: InMemorySecretStore([.anthropicAPIKey: "  "]), mode: .apiKey).check()
        let withKey = await EnvironmentChecker(locator: locator, runner: CommandRunner(), secrets: InMemorySecretStore([.anthropicAPIKey: "sk-ant-test"]), mode: .apiKey).check()

        #expect(withoutKey.provider == .apiKey(isStored: false))
        #expect(!withoutKey.isReady)
        #expect(withKey.provider == .apiKey(isStored: true))
        #expect(withKey.isReady)
        #expect(withKey.git == .found(path: bin.appending(path: "git"), version: "2.50.1"))
        #expect(withKey.claude == .found(path: bin.appending(path: "claude"), version: "2.1.309"))
    }

    @Test func signInModeChecksTheLoginWithoutTheShellKey() async throws {
        let bin = try FakeTools.make(["git": "echo 'git version 2.50.1'", "claude": signedInClaude])
        defer { try? FileManager.default.removeItem(at: bin) }
        let checker = EnvironmentChecker(
            locator: ToolLocator(searchDirectories: [bin]),
            runner: CommandRunner(environment: ["ANTHROPIC_API_KEY": "sk-ant-shell", "PATH": "/usr/bin:/bin"]),
            secrets: InMemorySecretStore([.anthropicAPIKey: "sk-ant-test"]),
            mode: .claudeSignIn
        )

        let report = await checker.check()

        #expect(report.provider == .claudeSignIn(account: "me@example.com", isSignedIn: true))
        #expect(report.isReady)
    }

    @Test func signInModeRejectsLoggedOutOrKeyOnlyClaude() async throws {
        for body in [
            #"if [ "$1" = "auth" ]; then echo '{"loggedIn": false}'; exit 1; else echo '2.1.309 (Claude Code)'; fi"#,
            #"if [ "$1" = "auth" ]; then echo '{"loggedIn": true, "authMethod": "api_key"}'; else echo '2.1.309 (Claude Code)'; fi"#,
        ] {
            let bin = try FakeTools.make(["claude": body])
            defer { try? FileManager.default.removeItem(at: bin) }
            let checker = EnvironmentChecker(locator: ToolLocator(searchDirectories: [bin]), runner: CommandRunner(), secrets: InMemorySecretStore(), mode: .claudeSignIn)

            #expect(await checker.check().provider == .claudeSignIn(account: nil, isSignedIn: false))
        }
    }

    let signedInClaude = #"""
    if [ "$1" = "auth" ]; then
      if [ -n "$ANTHROPIC_API_KEY" ]; then echo '{"loggedIn": true, "authMethod": "api_key"}'; else echo '{"loggedIn": true, "authMethod": "claude.ai", "email": "me@example.com"}'; fi
    else echo '2.1.309 (Claude Code)'; fi
    """#

    @Test func failingToolIsReportedAsBroken() async throws {
        let bin = try FakeTools.make(["git": "echo 'dyld: library not loaded' >&2; exit 3"])
        defer { try? FileManager.default.removeItem(at: bin) }
        let checker = EnvironmentChecker(locator: ToolLocator(searchDirectories: [bin]), runner: CommandRunner(), secrets: InMemorySecretStore(), mode: nil)

        #expect(await checker.check().git == .broken(path: bin.appending(path: "git"), message: "dyld: library not loaded"))
    }

    @Test func locatorMergesPathWithWellKnownDirectories() {
        let locator = ToolLocator(environment: ["PATH": "/custom/bin:/usr/bin"], homeDirectory: URL(fileURLWithPath: "/Users/me"))
        let paths = locator.searchDirectories.map(\.path)

        #expect(paths.first == "/custom/bin")
        #expect(paths.filter { $0 == "/usr/bin" }.count == 1)
        #expect(paths.contains("/opt/homebrew/bin"))
        #expect(paths.contains("/Users/me/.local/bin"))
        #expect(locator.environment(merging: ["HOME": "/Users/me"])["PATH"] == locator.searchPath)
    }

    @Test func inMemorySecretStoreRoundTrips() throws {
        let store = InMemorySecretStore()
        try store.write("one", for: .anthropicAPIKey)
        try store.write("two", for: .anthropicAPIKey)
        #expect(try store.read(.anthropicAPIKey) == "two")
        try store.delete(.anthropicAPIKey)
        #expect(try store.read(.anthropicAPIKey) == nil)
    }

    @Test func parsesAntigravityLoginStatusOutputs() {
        #expect(
            EnvironmentChecker.antigravityAuthStatus(from: "Signed in as user@example.com (Google OAuth).")
                == AntigravityAuthStatus(isSignedIn: true, account: "user@example.com", authMethod: "Google OAuth")
        )
        #expect(
            EnvironmentChecker.antigravityAuthStatus(from: "Signed in as dev@example.com.")
                == AntigravityAuthStatus(isSignedIn: true, account: "dev@example.com", authMethod: nil)
        )
        #expect(
            EnvironmentChecker.antigravityAuthStatus(from: "Signed in (Google OAuth).")
                == AntigravityAuthStatus(isSignedIn: true, account: nil, authMethod: "Google OAuth")
        )
        #expect(
            EnvironmentChecker.antigravityAuthStatus(from: "\r⠋ Checking...\r\u{001B}[32mSigned in as spinner@example.com (Google OAuth).\u{001B}[0m\n")
                == AntigravityAuthStatus(isSignedIn: true, account: "spinner@example.com", authMethod: "Google OAuth")
        )
        #expect(
            EnvironmentChecker.antigravityAuthStatus(from: "Not signed in.")
                == AntigravityAuthStatus(isSignedIn: false, account: nil, authMethod: nil)
        )
        #expect(
            EnvironmentChecker.antigravityAuthStatus(from: "Signed out")
                == AntigravityAuthStatus(isSignedIn: false, account: nil, authMethod: nil)
        )
        #expect(EnvironmentChecker.antigravityAuthStatus(from: "") == nil)
        #expect(EnvironmentChecker.antigravityAuthStatus(from: "unexpected output") == nil)
    }

    @Test func antigravityStatusAndBackwardCompatibleReadyChecks() throws {
        let agyFound = ToolCheck.found(path: URL(fileURLWithPath: "/usr/local/bin/agy"), version: "1.5.28")
        #expect(!AntigravityStatus.notInstalled.isSignedIn && !AntigravityStatus.notInstalled.isOK)
        #expect(!AntigravityStatus.broken(message: "bad").isSignedIn && !AntigravityStatus.broken(message: "bad").isOK)
        #expect(!AntigravityStatus.signedOut(problem: "out").isSignedIn && !AntigravityStatus.signedOut(problem: "out").isOK)
        #expect(AntigravityStatus.signedIn(account: "a@b.com", authMethod: "Google OAuth", verified: false, modelCount: 0, problem: "err").isSignedIn)
        #expect(!AntigravityStatus.signedIn(account: "a@b.com", authMethod: "Google OAuth", verified: false, modelCount: 0, problem: "err").isOK)
        #expect(!AntigravityStatus.signedIn(account: "a@b.com", authMethod: "Google OAuth", verified: true, modelCount: 0, problem: nil).isOK)
        #expect(!AntigravityStatus.signedIn(account: "a@b.com", authMethod: "Google OAuth", verified: true, modelCount: 2, problem: "err").isOK)
        #expect(AntigravityStatus.signedIn(account: "a@b.com", authMethod: "Google OAuth", verified: true, modelCount: 2, problem: nil).isOK)

        // Legacy report without agyStatus uses agy.isOK && agyProblem == nil
        let legacyReady = EnvironmentReport(git: agyFound, claude: .missing, provider: .notChosen, agy: agyFound, agyProblem: nil, agyStatus: nil)
        #expect(legacyReady.isAntigravityReady)
        let legacyFailed = EnvironmentReport(git: agyFound, claude: .missing, provider: .notChosen, agy: agyFound, agyProblem: "err", agyStatus: nil)
        #expect(!legacyFailed.isAntigravityReady)

        // Structured agyStatus takes precedence
        let structuredOut = EnvironmentReport(git: agyFound, claude: .missing, provider: .notChosen, agy: agyFound, agyProblem: nil, agyStatus: .signedOut(problem: nil))
        #expect(!structuredOut.isAntigravityReady)

        // Older JSON payload without agyStatus decodes with agyStatus == nil
        let legacyJSON = """
        {"git":{"found":{"path":"file:///usr/bin/git","version":"2.50.1"}},"claude":{"missing":{}},"provider":{"notChosen":{}},"agy":{"found":{"path":"file:///usr/local/bin/agy","version":"1.5.28"}}}
        """
        let decoded = try JSONDecoder().decode(EnvironmentReport.self, from: Data(legacyJSON.utf8))
        #expect(decoded.agyStatus == nil)
        #expect(decoded.isAntigravityReady)
    }

    @Test func environmentCheckerPopulatesAntigravityStatusForAllStates() async throws {
        // Signed in + verified models
        let verifiedBin = try FakeTools.make([
            "git": "echo 'git version 2.50.1'",
            "agy": #"""
            case "$1" in
              --version) echo "1.5.28" ;;
              login) echo "Signed in as verified@example.com (Google OAuth)." ;;
              models) printf 'gemini-4-neon-high\tGemini 4 Neon (High)\ngemini-4-hydrogen-low\tGemini 4 Hydrogen (Low)\n' ;;
            esac
            """#,
        ])
        defer { try? FileManager.default.removeItem(at: verifiedBin) }
        let verified = await EnvironmentChecker(locator: ToolLocator(searchDirectories: [verifiedBin]), runner: CommandRunner(), secrets: InMemorySecretStore(), mode: nil).check()
        #expect(verified.agyStatus == .signedIn(account: "verified@example.com", authMethod: "Google OAuth", verified: true, modelCount: 2, problem: nil))
        #expect(verified.isAntigravityReady)

        // Signed in according to login --status, but agy models fails
        let unverifiedBin = try FakeTools.make([
            "git": "echo 'git version 2.50.1'",
            "agy": #"""
            case "$1" in
              --version) echo "1.5.28" ;;
              login) echo "Signed in as stale@example.com (Google OAuth)." ;;
              models) echo "network error" >&2; exit 1 ;;
            esac
            """#,
        ])
        defer { try? FileManager.default.removeItem(at: unverifiedBin) }
        let unverified = await EnvironmentChecker(locator: ToolLocator(searchDirectories: [unverifiedBin]), runner: CommandRunner(), secrets: InMemorySecretStore(), mode: nil).check()
        #expect(unverified.agyStatus == .signedIn(account: "stale@example.com", authMethod: "Google OAuth", verified: false, modelCount: 0, problem: "network error"))
        #expect(!unverified.isAntigravityReady)

        // Broken agy binary
        let brokenBin = try FakeTools.make(["agy": "echo 'dyld failure' >&2; exit 2"])
        defer { try? FileManager.default.removeItem(at: brokenBin) }
        let broken = await EnvironmentChecker(locator: ToolLocator(searchDirectories: [brokenBin]), runner: CommandRunner(), secrets: InMemorySecretStore(), mode: nil).check()
        #expect(broken.agyStatus == .broken(message: "dyld failure"))
        #expect(!broken.isAntigravityReady)

        // Missing agy binary
        let missing = await EnvironmentChecker(locator: ToolLocator(searchDirectories: []), runner: CommandRunner(), secrets: InMemorySecretStore(), mode: nil).check()
        #expect(missing.agyStatus == .notInstalled)
        #expect(!missing.isAntigravityReady)
    }

    @Test func daemonEnvironmentDecodesWithoutNewAntigravityFieldsAndRoundTrips() throws {
        let olderJSON = #"{"hostName":"mac","homeDirectory":"/Users/me","providerReady":true,"processEnvironment":{}}"#
        let decoded = try JSONDecoder().decode(DaemonEnvironment.self, from: Data(olderJSON.utf8))
        #expect(decoded.agyAccount == nil)
        #expect(decoded.agyReady == nil)

        let current = DaemonEnvironment(agyAccount: "dev@example.com", agyReady: true)
        let roundTripped = try JSONDecoder().decode(DaemonEnvironment.self, from: JSONEncoder().encode(current))
        #expect(roundTripped.agyAccount == "dev@example.com")
        #expect(roundTripped.agyReady == true)
    }
}

enum FakeTools {
    static func make(_ scripts: [String: String]) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appending(path: "saturn-bin-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for (name, body) in scripts {
            let url = directory.appending(path: name)
            try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        return directory
    }
}
