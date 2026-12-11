import Foundation
import GRDB
import Testing
@testable import SaturnCore

struct FakeCapabilityHost {
    let root: URL
    let home: URL
    let bin: URL
    let executable: URL

    init(system: String, environment: [String: String] = [:], tools: [String: String] = [:]) throws {
        root = FileManager.default.temporaryDirectory.appending(path: "saturn-caps-\(UUID().uuidString)", directoryHint: .isDirectory)
        home = root.appending(path: "home", directoryHint: .isDirectory)
        bin = root.appending(path: "bin", directoryHint: .isDirectory)
        executable = root.appending(path: "ssh")
        let temp = root.appending(path: "tmp", directoryHint: .isDirectory)
        for directory in [home, bin, temp] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        for tool in ["sh", "mktemp", "rm", "cat", "head", "sleep", "kill"] {
            let path = ["/usr/bin/\(tool)", "/bin/\(tool)"].first { FileManager.default.isExecutableFile(atPath: $0) }!
            try FileManager.default.createSymbolicLink(atPath: bin.appending(path: tool).path, withDestinationPath: path)
        }
        try write("uname", "echo \(system)")
        for (name, body) in tools { try write(name, body) }
        let variables = (["HOME": home.path, "PATH": bin.path, "TMPDIR": temp.path].merging(environment) { $1 })
            .map { "\($0.key)=\(ShellQuote.quote($0.value))" }.sorted().joined(separator: " ")
        try write("../ssh", """
            while [ "$1" != "--" ]; do shift; done
            shift 2
            cd \(ShellQuote.quote(home.path)) && exec /usr/bin/env -i \(variables) /bin/sh -c "$1"
            """)
    }

    func write(_ name: String, _ body: String) throws {
        let file = bin.appending(path: name)
        try "#!/bin/sh\n\(body)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    var probe: HostCapabilityProbe {
        HostCapabilityProbe(transport: .ssh(SSHClient(destination: "devbox", executable: executable, controlDirectory: nil)))
    }

    func remove() { try? FileManager.default.removeItem(at: root) }
}

@Suite struct HostCapabilityProbeTests {
    static let screenshotWorks = #"for f; do :; done; printf png > "$f""#

    @Test func parsesFoundAndMissingRecordsAndIgnoresUnknownCapabilities() throws {
        let output = "display\0missing\0No GUI session.\0docker\0found\0/usr/bin/docker\0teleport\0found\0x\0sudo\0missing\0\0"
        let parsed = try HostCapabilityProbe.parse(output, host: "devbox", checkedAt: Date(timeIntervalSince1970: 5))
        #expect(parsed.host == "devbox")
        #expect(parsed.available == [.docker])
        #expect(parsed.details == [.display: "No GUI session.", .docker: "/usr/bin/docker"])
        #expect(parsed.checkedAt == Date(timeIntervalSince1970: 5))
    }

    @Test func rejectsOutputItCantRead() {
        #expect(throws: HostCapabilityProbeError.unexpectedOutput) { try HostCapabilityProbe.parse("", host: nil, checkedAt: .now) }
        #expect(throws: HostCapabilityProbeError.unexpectedOutput) { try HostCapabilityProbe.parse("display\0found\0", host: nil, checkedAt: .now) }
        #expect(throws: HostCapabilityProbeError.unexpectedOutput) { try HostCapabilityProbe.parse("bash: not found", host: nil, checkedAt: .now) }
    }

    @Test func aHeadlessLinuxServerHasNoDisplayNoBrowserAndNothingElse() async throws {
        let host = try FakeCapabilityHost(system: "Linux")
        defer { host.remove() }
        let capabilities = try await host.probe.probe()
        #expect(capabilities.host == "devbox")
        #expect(capabilities.available.isEmpty)
        #expect(capabilities.detail(.display) == "DISPLAY and WAYLAND_DISPLAY aren’t set, and Xvfb isn’t installed.")
        #expect(capabilities.detail(.headlessBrowser)?.hasPrefix("No chromium") == true)
        #expect(capabilities.detail(.xcodebuild) == "xcodebuild isn’t installed.")
        #expect(capabilities.detail(.docker) == "docker isn’t installed.")
        #expect(capabilities.detail(.networkEgress)?.hasPrefix("curl isn’t installed") == true)
        #expect(capabilities.detail(.sudo) == "sudo isn’t installed.")

        let testing = TestingExpectations(expectations: [.unit, .screenshots])
        let effective = EffectiveExpectations.resolve(testing: testing, capabilities: capabilities)
        #expect(effective.resolution(of: .screenshots) == .fallback("recording or terminal log"))
    }

    @Test func aLinuxHostWithToolsReportsEachOne() async throws {
        let host = try FakeCapabilityHost(system: "Linux", environment: ["DISPLAY": ":1"], tools: [
            "chromium": "exit 0",
            "docker": #"[ "$1" = info ] && exit 0; exit 1"#,
            "curl": #"case "$*" in *"--max-time 5"*"https://github.com"*) exit 0 ;; esac; exit 9"#,
            "sudo": #"[ "$1" = -n ] && exit 0; exit 1"#,
            "xcodebuild": "echo 'Xcode 26.0'; echo 'Build version 17A1'",
        ])
        defer { host.remove() }
        let capabilities = try await host.probe.probe()
        #expect(capabilities.available == Set(HostCapability.allCases))
        #expect(capabilities.detail(.display) == "DISPLAY is :1")
        #expect(capabilities.detail(.headlessBrowser) == host.bin.appending(path: "chromium").path)
        #expect(capabilities.detail(.xcodebuild) == "Xcode 26.0")
        #expect(capabilities.detail(.networkEgress) == "Reached https://github.com")
    }

    @Test func linuxFindsAVirtualDisplayAndAPlaywrightBrowser() async throws {
        let host = try FakeCapabilityHost(system: "Linux", tools: ["xvfb-run": "exit 0", "docker": "exit 1"])
        defer { host.remove() }
        try FileManager.default.createDirectory(at: host.home.appending(path: ".cache/ms-playwright/chromium-1140"), withIntermediateDirectories: true)
        let capabilities = try await host.probe.probe()
        #expect(capabilities.has(.display))
        #expect(capabilities.detail(.display)?.contains("xvfb-run") == true)
        #expect(capabilities.has(.headlessBrowser))
        #expect(capabilities.detail(.headlessBrowser)?.hasSuffix("ms-playwright/chromium-1140") == true)
        #expect(!capabilities.has(.docker))
        #expect(capabilities.detail(.docker) == "docker is installed, but its daemon didn’t answer within 10 seconds.")
    }

    @Test func aMacWithoutScreenRecordingPermissionReportsNoDisplayAndNamesThePermission() async throws {
        let host = try FakeCapabilityHost(system: "Darwin", tools: ["launchctl": "echo Aqua", "screencapture": "echo 'could not create image from display' >&2; exit 1"])
        defer { host.remove() }
        let capabilities = try await host.probe.probe()
        #expect(!capabilities.has(.display))
        #expect(capabilities.detail(.display)?.contains("Screen Recording permission") == true)
        #expect(capabilities.detail(.display)?.contains("Privacy & Security") == true)
    }

    @Test func aMacInAGUISessionWithPermissionHasADisplayAndLeavesNoTrialFile() async throws {
        let host = try FakeCapabilityHost(system: "Darwin", tools: ["launchctl": "echo Aqua", "screencapture": Self.screenshotWorks])
        defer { host.remove() }
        let capabilities = try await host.probe.probe()
        #expect(capabilities.has(.display))
        #expect(try FileManager.default.contentsOfDirectory(atPath: host.root.appending(path: "tmp").path).isEmpty)
    }

    @Test func aMacReachedOverSSHWithoutAGUISessionHasNoDisplay() async throws {
        let host = try FakeCapabilityHost(system: "Darwin", tools: ["launchctl": "echo Background", "screencapture": Self.screenshotWorks])
        defer { host.remove() }
        let capabilities = try await host.probe.probe()
        #expect(!capabilities.has(.display))
        #expect(capabilities.detail(.display)?.hasPrefix("No GUI session (Background)") == true)
    }

    @Test func aHungCheckIsCutOffWithoutTheTimeoutCommand() async throws {
        let host = try FakeCapabilityHost(system: "Linux", tools: ["sudo": "exec sleep 60", "docker": "exit 0"])
        defer { host.remove() }
        let clock = ContinuousClock()
        let started = clock.now
        let capabilities = try await host.probe.probe()
        #expect(clock.now - started < .seconds(20))
        #expect(!capabilities.has(.sudo))
        #expect(capabilities.detail(.sudo) == "sudo needs a password.")
        #expect(capabilities.has(.docker))
    }

    @Test func theWholeProbeIsTimeBoxed() async throws {
        let host = try FakeCapabilityHost(system: "Linux")
        defer { host.remove() }
        try host.write("../ssh", "exec sleep 30")
        let probe = HostCapabilityProbe(transport: .ssh(SSHClient(destination: "devbox", executable: host.executable, controlDirectory: nil)), timeout: .seconds(1))
        await #expect(throws: HostCapabilityProbeError.timedOut(seconds: 1)) { try await probe.probe() }
    }

    @Test func runsLocallyThroughAProcess() async throws {
        let host = try FakeCapabilityHost(system: "Linux", tools: ["docker": "exit 0"])
        defer { host.remove() }
        let runner = CommandRunner(environment: ["PATH": host.bin.path, "HOME": host.home.path, "TMPDIR": host.root.appending(path: "tmp").path])
        let capabilities = try await HostCapabilityProbe(transport: .local(runner)).probe()
        #expect(capabilities.host == nil)
        #expect(capabilities.available == [.docker])
        #expect(capabilities.details.count == HostCapability.allCases.count)
    }
}

@MainActor
@Suite struct HostCapabilityStorageTests {
    @Test func theLatestResultPerHostSurvivesReopeningTheDatabase() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "saturn-caps-db-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "saturn.sqlite")
        let checked = Date(timeIntervalSince1970: 1_700_000_000)
        do {
            let database = try AppDatabase.open(at: url)
            try database.saveHostCapabilities(HostCapabilities(available: [.display], details: [.display: "old"], checkedAt: checked))
            try database.saveHostCapabilities(HostCapabilities(available: [.docker], details: [.docker: "/usr/bin/docker", .display: "gone"], checkedAt: checked))
            try database.saveHostCapabilities(HostCapabilities(host: "devbox", available: [], checkedAt: checked))
        }
        let reopened = try AppDatabase.open(at: url)
        let local = try #require(try reopened.hostCapabilities(host: nil))
        #expect(local.available == [.docker])
        #expect(local.details == [.docker: "/usr/bin/docker", .display: "gone"])
        #expect(local.checkedAt == checked)
        #expect(try reopened.hostCapabilities(host: "devbox")?.available == [])
        #expect(try reopened.writer.read { db in try Int.fetchOne(db, sql: "SELECT count(*) FROM hostCapabilities") } == 2)
    }

    @Test func aRunsEffectiveExpectationsSurviveReopeningTheDatabase() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "saturn-caps-db-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appending(path: "saturn.sqlite")
        let effective = EffectiveExpectations.resolve(
            testing: TestingExpectations(expectations: [.unit, .screenshots, .useApp]),
            capabilities: HostCapabilities(available: [], checkedAt: Date(timeIntervalSince1970: 1_700_000_000))
        )
        let runId: Int64
        do {
            let database = try AppDatabase.open(at: url)
            let project = try database.openProject(at: directory)
            let chat = try database.insert(Chat(projectId: project.id!, title: "T", body: "", source: .chat, status: .running, createdAt: .now, updatedAt: .now))
            var run = try database.insert(Run(projectId: project.id!, taskId: chat.id!, workflow: "w", status: .running, startedAt: .now), state: RunEngineState())
            runId = try #require(run.id)
            try database.setEffectiveExpectations(effective, runId: runId)
            run.status = .succeeded
            try database.save(run)
        }
        let reopened = try AppDatabase.open(at: url)
        #expect(try reopened.effectiveExpectations(runId: runId) == effective)
        #expect(try reopened.effectiveExpectations(runId: runId)?.downgrades.count == 2)
    }

    func monitor(_ database: AppDatabase, probe: @escaping @MainActor (Project) async throws -> HostCapabilities) -> HostCapabilityMonitor {
        HostCapabilityMonitor(database: database, probe: probe)
    }

    @Test func reusesAResultYoungerThanAMinuteAndProbesAgainAfter() async throws {
        let database = try AppDatabase.inMemory()
        let project = Project(name: "p", path: "/tmp/p", isOpen: true, createdAt: .now, lastOpenedAt: .now)
        var probes = 0
        var now = Date(timeIntervalSince1970: 10_000)
        let monitor = monitor(database) { _ in
            probes += 1
            return HostCapabilities(available: [.docker], checkedAt: now)
        }
        monitor.clock = { now }
        _ = try await monitor.current(for: project)
        now += 30
        _ = try await monitor.current(for: project)
        #expect(probes == 1)
        now += 31
        _ = try await monitor.current(for: project)
        #expect(probes == 2)
        _ = try await monitor.recheck(project)
        #expect(probes == 3)
    }

    @Test func aFailedProbeFallsBackToTheLastStoredResultThenToTestingYaml() async throws {
        let database = try AppDatabase.inMemory()
        let project = Project(name: "p", path: "/tmp/p", isOpen: true, createdAt: .now, lastOpenedAt: .now)
        let testing = TestingExpectations(expectations: [.unit, .screenshots])
        let monitor = monitor(database) { _ in throw HostCapabilityProbeError.timedOut(seconds: 30) }

        let raw = await monitor.expectations(for: project, testing: testing)
        #expect(raw.expectations?.promptBlock == testing.promptBlock)
        #expect(raw.problem?.contains("didn’t finish within 30 seconds") == true)
        #expect(raw.problem?.contains("uses testing.yaml as written") == true)
        #expect(raw.expectations?.note == raw.problem)

        try database.saveHostCapabilities(HostCapabilities(available: [], checkedAt: Date(timeIntervalSince1970: 0)))
        let stored = await monitor.expectations(for: project, testing: testing)
        #expect(stored.expectations?.resolution(of: .screenshots) == .fallback("recording or terminal log"))
        #expect(stored.problem?.contains("uses the result from") == true)
    }
}

@MainActor
@Suite(.serialized) struct HostCapabilityRunTests {
    typealias Setup = WorkflowDriverTests.Setup

    static let headless = HostCapabilities(available: [.docker, .networkEgress], details: [.display: "No display."], checkedAt: .now)

    func makeChat(testing: String, probe: @escaping @MainActor (Project) async throws -> HostCapabilities) async throws -> (Setup, ChatSession) {
        let setup = try await WorkflowDriverTests().makeSetup()
        try testing.write(to: TestingExpectations.file(in: setup.harness.repo.root), atomically: true, encoding: .utf8)
        let chat = ChatSession(runtime: setup.harness.runtime, engine: setup.engine, driver: setup.driver)
        chat.capabilities.probe = probe
        return (setup, chat)
    }

    func startProposal(_ setup: Setup, _ chat: ChatSession) async throws -> (Chat, Run) {
        let task = try await chat.createRequest("CHAT-PROPOSE build alpha and beta", in: setup.project, kind: .task)
        try await waitUntil { ((try? setup.harness.database.chatMessages(taskId: task.id!)) ?? []).contains { $0.kind == .proposal } }
        let proposal = try #require(try setup.harness.database.chatMessages(taskId: task.id!).first { $0.kind == .proposal })
        return (task, try await chat.start(proposal, in: setup.project))
    }

    func transcript(_ setup: Setup, _ agent: Agent) throws -> String {
        try String(contentsOf: setup.harness.runtime.paths.transcript(agent.id!), encoding: .utf8)
    }

    @Test func aHeadlessHostAdaptsTheBuilderAndQAPromptsAndRecordsItOnTheRun() async throws {
        let (setup, chat) = try await makeChat(testing: "expectations: [unit, screenshots, use_app]\n") { _ in Self.headless }
        defer { setup.harness.cleanUp() }
        let (_, run) = try await startProposal(setup, chat)

        let effective = try #require(try setup.harness.database.effectiveExpectations(runId: run.id!))
        #expect(effective.downgrades.map(\.summary) == [
            "Screenshots → recording or terminal log",
            "Using the app dropped: no display and no headless browser on this host",
        ])
        #expect(try setup.harness.database.hostCapabilities(host: nil)?.available == Self.headless.available)

        try await WorkflowDriverTests().waitForHold(setup, run: run, .planApproval)
        let planStep = try setup.harness.database.runSteps(runId: run.id!).first { $0.stepId == "plan" }
        let plan = try #require(planStep?.output.flatMap { try? JSONDecoder().decode(StepOutput.self, from: Data($0.utf8)) }?.plan)
        try setup.engine.approvePlan(run, plan: plan)
        try await WorkflowDriverTests().waitForHold(setup, run: run, .approval, timeout: .seconds(60))

        let agents = try setup.harness.database.agents(inProject: setup.project.id!).filter { $0.runId == run.id }
        let builders = agents.filter { $0.planTaskId != nil }
        #expect(builders.count == 2)
        for builder in builders {
            let text = try transcript(setup, builder)
            #expect(text.contains("Screenshots → recording or terminal log. This host has no display and no headless browser."))
            #expect(text.contains("Using the app dropped: no display and no headless browser on this host."))
            #expect(!text.contains("Run the app and use the changed feature yourself."))
        }
        let checker = try #require(agents.first { $0.kind == .checker })
        let qa = try transcript(setup, checker)
        #expect(qa.contains("Screenshots → recording or terminal log"))
        #expect(qa.contains("don’t fail the check for an expectation that was dropped"))
        try setup.engine.resolveApproval(run, approved: false)
    }

    @Test func aFailingProbeNeverBlocksTheRunAndItUsesTestingYamlAsWritten() async throws {
        let (setup, chat) = try await makeChat(testing: "expectations: [unit, screenshots]\n") { _ in
            throw HostCapabilityProbeError.timedOut(seconds: 30)
        }
        defer { setup.harness.cleanUp() }
        let (task, run) = try await startProposal(setup, chat)

        let effective = try #require(try setup.harness.database.effectiveExpectations(runId: run.id!))
        #expect(!effective.isDowngraded)
        #expect(effective.promptBlock == TestingExpectations(expectations: [.unit, .screenshots]).promptBlock)
        let note = try #require(try setup.harness.database.chatMessages(taskId: task.id!).last { $0.kind == .note && $0.runId == run.id })
        #expect(note.text == "The host capability check failed (The capability check didn’t finish within 30 seconds.) and there’s no earlier result, so this run uses testing.yaml as written.")
        #expect(effective.note == note.text)
        try await WorkflowDriverTests().waitForHold(setup, run: run, .planApproval)
        try await setup.engine.cancel(try #require(setup.engine.runs[run.id!]))
    }

    @Test func aFailingProbeUsesTheLastStoredResultAndAFreshOneIsReused() async throws {
        var probes = 0
        let (setup, chat) = try await makeChat(testing: "expectations: [unit, screenshots]\n") { _ in
            probes += 1
            throw HostCapabilityProbeError.unexpectedOutput
        }
        defer { setup.harness.cleanUp() }
        try setup.harness.database.saveHostCapabilities(HostCapabilities(available: [.headlessBrowser], checkedAt: Date(timeIntervalSinceNow: -3600)))
        let (task, run) = try await startProposal(setup, chat)
        #expect(probes == 1)
        let effective = try #require(try setup.harness.database.effectiveExpectations(runId: run.id!))
        #expect(effective.resolution(of: .screenshots) == .fallback("headless-browser screenshots"))
        #expect(try setup.harness.database.chatMessages(taskId: task.id!).contains { $0.kind == .note && $0.text.contains("uses the result from") })
        try await WorkflowDriverTests().waitForHold(setup, run: run, .planApproval)
        try await setup.engine.cancel(try #require(setup.engine.runs[run.id!]))

        try setup.harness.database.saveHostCapabilities(HostCapabilities(available: [.display], checkedAt: .now))
        let (_, second) = try await startProposal(setup, chat)
        #expect(probes == 1)
        #expect(try setup.harness.database.effectiveExpectations(runId: second.id!)?.isDowngraded == false)
        try await WorkflowDriverTests().waitForHold(setup, run: second, .planApproval)
        try await setup.engine.cancel(try #require(setup.engine.runs[second.id!]))
    }
}
