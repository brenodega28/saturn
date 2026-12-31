import Foundation
import Observation
import SaturnCore
import Testing
@testable import Saturn

@MainActor
@Suite(.serialized)
struct AntigravityAccountTests {
    nonisolated static let actions: [AntigravityAuthAction] = [.signingIn, .signingOut, .verifying]

    @Test(arguments: actions)
    func anActionSendsItsCommandAndAppliesTheReportItGetsBack(_ action: AntigravityAuthAction) async throws {
        let account = try await TestAccount.connected()
        defer { account.close() }
        account.server.answer(with: .ready)

        await account.perform(action)

        #expect(account.server.commands == [Self.commandName(action)])
        #expect(account.model.environment == .ready)
        #expect(account.action == nil)
        #expect(account.error == nil)
    }

    @Test(arguments: actions)
    func anActionIsShownFromItsStartUntilItsReply(_ action: AntigravityAuthAction) async throws {
        let account = try await TestAccount.connected()
        defer { account.close() }
        account.server.answer(with: .ready)
        account.server.isHeld = true

        let running = Task { await account.perform(action) }
        try await account.server.waitForCommands(1)
        #expect(account.action == action)

        account.server.isHeld = false
        await running.value
        #expect(account.action == nil)
    }

    @Test func signingInMarksTheAccountCheckedOnlyWhenItIsReady() async throws {
        let account = try await TestAccount.connected()
        defer { account.close() }

        account.server.answer(with: .signedOut)
        await account.perform(.signingIn)
        #expect(account.lastVerifiedAt == nil)
        #expect(account.model.environment == .signedOut)

        account.server.answer(with: nil)
        await account.perform(.signingIn)
        #expect(account.lastVerifiedAt == nil)
        #expect(account.model.environment == nil)

        account.server.answer(with: .ready)
        let start = Date.now
        await account.perform(.signingIn)
        #expect(try #require(account.lastVerifiedAt) >= start)
    }

    @Test func signingInWithoutBecomingReadyKeepsTheEarlierCheck() async throws {
        let account = try await TestAccount.connected()
        defer { account.close() }
        let checkedAt = try await account.verified()

        account.server.answer(with: .signedOut)
        await account.perform(.signingIn)
        #expect(account.lastVerifiedAt == checkedAt)
        #expect(account.error == nil)
    }

    @Test(arguments: [EnvironmentReport.ready, .signedOut, nil])
    func verifyingMarksTheAccountCheckedWhateverTheReportSays(_ report: EnvironmentReport?) async throws {
        let account = try await TestAccount.connected()
        defer { account.close() }
        let checkedAt = try await account.verified()

        account.server.answer(with: report)
        await account.perform(.verifying)
        #expect(try #require(account.lastVerifiedAt) > checkedAt)
        #expect(account.model.environment == report)
    }

    @Test(arguments: [EnvironmentReport.ready, .signedOut, nil])
    func signingOutForgetsTheCheckWhateverTheReportSays(_ report: EnvironmentReport?) async throws {
        let account = try await TestAccount.connected()
        defer { account.close() }
        _ = try await account.verified()

        account.server.answer(with: report)
        await account.perform(.signingOut)
        #expect(account.lastVerifiedAt == nil)
        #expect(account.model.environment == report)
    }

    @Test(arguments: actions)
    func aFailureShowsTheDaemonsMessageAndChangesNothingElse(_ action: AntigravityAuthAction) async throws {
        let account = try await TestAccount.connected()
        defer { account.close() }
        let checkedAt = try await account.verified()

        account.server.fail(with: "Antigravity said no.")
        await account.perform(action)
        #expect(account.error == "Antigravity said no.")
        #expect(account.action == nil)
        #expect(account.lastVerifiedAt == checkedAt)
        #expect(account.model.environment == .ready)
    }

    @Test(arguments: actions)
    func anActionWithoutAConnectionShowsWhy(_ action: AntigravityAuthAction) async throws {
        let account = try TestAccount()
        defer { account.close() }

        await account.perform(action)
        #expect(account.error == "Not connected to Orbit on Test Mac.")
        #expect(account.action == nil)
        #expect(account.lastVerifiedAt == nil)
    }

    @Test(arguments: actions)
    func startingAnActionClearsTheLastError(_ action: AntigravityAuthAction) async throws {
        let account = try await TestAccount.connected()
        defer { account.close() }
        account.server.fail(with: "First failure.")
        await account.perform(action)
        #expect(account.error == "First failure.")

        account.server.fail(with: "Second failure.")
        account.server.isHeld = true
        let running = Task { await account.perform(action) }
        try await account.server.waitForCommands(2)
        #expect(account.error == nil)

        account.server.isHeld = false
        await running.value
        #expect(account.error == "Second failure.")
    }

    @Test(arguments: zip(actions, [.signingOut, .verifying, .signingIn] as [AntigravityAuthAction]))
    func aSecondActionWhileOneRunsDoesNothing(_ first: AntigravityAuthAction, _ second: AntigravityAuthAction) async throws {
        let account = try await TestAccount.connected()
        defer { account.close() }
        let checkedAt = try await account.verified()
        account.server.fail(with: "The first action failed.")
        account.server.isHeld = true
        let running = Task { await account.perform(first) }
        try await account.server.waitForCommands(2)

        let ignored = Task { await account.perform(second) }
        try await Task.sleep(for: .milliseconds(50))
        #expect(account.action == first)
        #expect(account.lastVerifiedAt == checkedAt)

        account.server.isHeld = false
        await running.value
        await ignored.value
        #expect(account.error == "The first action failed.")
        #expect(account.action == nil)
        #expect(account.lastVerifiedAt == checkedAt)
        #expect(account.server.commands == [Self.commandName(.verifying), Self.commandName(first)])
    }

    @Test func everyChangeReachesAnObserver() async throws {
        let account = try await TestAccount.connected()
        defer { account.close() }

        account.server.answer(with: .ready)
        account.server.isHeld = true
        let started = account.changes { $0.action }
        let checked = account.changes { $0.lastVerifiedAt }
        let running = Task { await account.perform(.verifying) }
        try await account.server.waitForCommands(1)
        #expect(started.count == 1)

        let ended = account.changes { $0.action }
        account.server.isHeld = false
        await running.value
        #expect(ended.count == 1)
        #expect(checked.count == 1)

        let failed = account.changes { $0.error }
        account.server.fail(with: "No.")
        await account.perform(.verifying)
        #expect(failed.count == 1)

        let forgotten = account.changes { $0.lastVerifiedAt }
        account.server.answer(with: .signedOut)
        await account.perform(.signingOut)
        #expect(forgotten.count == 1)
    }

    static func commandName(_ action: AntigravityAuthAction) -> String {
        switch action {
        case .signingIn: "settings.signInAntigravity"
        case .signingOut: "settings.signOutAntigravity"
        case .verifying: "settings.checkEnvironment"
        }
    }
}

@MainActor
private struct TestAccount {
    let model: AppModel
    let connection: DaemonConnection
    let server: ScriptedServer

    var action: AntigravityAuthAction? { model.antigravityAuthAction }
    var error: String? { model.antigravityAuthError }
    var lastVerifiedAt: Date? { model.antigravityLastVerifiedAt }

    func perform(_ action: AntigravityAuthAction) async {
        switch action {
        case .signingIn: await model.signInAntigravity()
        case .signingOut: await model.signOutAntigravity()
        case .verifying: await model.verifyAntigravity()
        }
    }

    init() throws {
        let (model, connection, identity, fake) = try StartupEnvironmentTests.makeFakeDaemonApp()
        self.model = model
        self.connection = connection
        server = ScriptedServer(fake: fake, identity: identity)
    }

    static func connected() async throws -> TestAccount {
        let account = try TestAccount()
        account.server.answer(with: .signedOut)
        account.server.start()
        account.connection.start()
        try await waitUntil { account.model.environment != nil && !account.model.isCheckingEnvironment }
        account.server.forgetCommands()
        return account
    }

    func verified() async throws -> Date {
        server.answer(with: .ready)
        await perform(.verifying)
        return try #require(lastVerifiedAt)
    }

    func changes(of value: @escaping @MainActor (TestAccount) -> some Any) -> ChangeCount {
        let changes = ChangeCount()
        withObservationTracking { _ = value(self) } onChange: { MainActor.assumeIsolated { changes.count += 1 } }
        return changes
    }

    func close() {
        connection.stop()
        server.fake.close()
    }
}

@MainActor
private final class ChangeCount {
    var count = 0
}

@MainActor
private final class ScriptedServer {
    let fake: StartupEnvironmentTests.FakeDaemonServer
    let identity: DaemonIdentity
    var isHeld = false
    private(set) var commands: [String] = []
    private var reply = StartupEnvironmentTests.FakeReply.ok(Data("{}".utf8))

    init(fake: StartupEnvironmentTests.FakeDaemonServer, identity: DaemonIdentity) {
        self.fake = fake
        self.identity = identity
    }

    func start() {
        let accountCommands = Set(AntigravityAccountTests.actions.map(AntigravityAccountTests.commandName))
        fake.start(identity: identity, daemonEnv: Self.environment(nil)) { [weak self] envelope in
            if envelope.name == SettingsCommands.Get.name { return .ok(try JSONEncoder().encode(DaemonSettings())) }
            guard let self, accountCommands.contains(envelope.name) else { return .ok(Data("{}".utf8)) }
            commands.append(envelope.name)
            while isHeld { try await Task.sleep(for: .milliseconds(5)) }
            return reply
        }
    }

    func answer(with report: EnvironmentReport?) {
        reply = .ok(try! JSONEncoder().encode(Self.environment(report)))
    }

    func fail(with message: String) {
        reply = .failure(CommandFailure(code: .failed, message: message))
    }

    func forgetCommands() {
        commands = []
    }

    func waitForCommands(_ count: Int) async throws {
        try await waitUntil { self.commands.count >= count }
    }

    private static func environment(_ report: EnvironmentReport?) -> DaemonEnvironment {
        var environment = DaemonEnvironment(providerMode: nil, providerReady: false)
        environment.report = report
        return environment
    }
}

@MainActor
private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(20)
    while !condition() {
        guard ContinuousClock.now < deadline else { throw CancellationError() }
        try await Task.sleep(for: .milliseconds(5))
    }
}

private extension EnvironmentReport {
    static let ready = report(agyStatus: .signedIn(account: "dev@example.com", authMethod: "Google OAuth", verified: true, modelCount: 12, problem: nil))
    static let signedOut = report(agyStatus: .signedOut(problem: nil))

    static func report(agyStatus: AntigravityStatus) -> EnvironmentReport {
        EnvironmentReport(
            git: .found(path: URL(fileURLWithPath: "/usr/bin/git"), version: "2.50.0"),
            claude: .missing,
            provider: .notChosen,
            agy: .found(path: URL(fileURLWithPath: "/usr/local/bin/agy"), version: "1.5.28"),
            agyStatus: agyStatus
        )
    }
}
