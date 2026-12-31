import Darwin
import Foundation
import Testing
@testable import SaturnCore

@MainActor
@Suite(.serialized) struct AppInstanceManagerTests {
    static let detailInterval: Duration = .milliseconds(400)

    let folder: URL
    let manager: AppInstanceManager
    let events = EventLog()

    final class EventLog {
        var changes: [(Int64, [AppInstance])] = []
        var times: [ContinuousClock.Instant] = []
    }

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "saturn-apps-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        manager = AppInstanceManager(
            environment: ToolLocator().environment(merging: ["HOME": FileManager.default.homeDirectoryForCurrentUser.path]),
            killGracePeriod: .milliseconds(200), portWait: .seconds(1), portPollInterval: .milliseconds(50),
            memorySampleInterval: .milliseconds(50), detailPublishInterval: Self.detailInterval
        )
        let events = events
        manager.onChange = { projectId, instances in
            events.changes.append((projectId, instances))
            events.times.append(.now)
        }
    }

    func eventually(_ timeout: Duration = .seconds(10), _ condition: () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while ContinuousClock.now < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(25))
        }
        return condition()
    }

    static func isGroupAlive(_ group: pid_t) -> Bool {
        kill(-group, 0) == 0 || errno == EPERM
    }

    @Test func runsTwoNamedInstancesSideBySide() async throws {
        let web = try await manager.start(projectId: 1, name: "web", command: "echo web-up; sleep 30", directory: folder, branch: "main", port: nil)
        let api = try await manager.start(projectId: 1, name: "api", command: "echo api-up; sleep 30", directory: folder, branch: "main", port: nil)
        #expect(web.state == .starting)
        #expect(api.state == .starting)
        #expect(manager.instances(projectId: 1).map(\.name) == ["web", "api"])
        #expect(manager.instances(projectId: 2).isEmpty)
        let webGroup = try #require(manager.processGroup(projectId: 1, name: "web"))
        let apiGroup = try #require(manager.processGroup(projectId: 1, name: "api"))
        #expect(webGroup != apiGroup)
        #expect(await eventually { manager.instances(projectId: 1).allSatisfy { $0.state == .running } })
        #expect(await eventually { (try? manager.logs(projectId: 1, name: "web"))?.contains { $0.text == "web-up" } == true })
        #expect(try manager.logs(projectId: 1, name: "api").contains { $0.text == "api-up" })
        #expect(try !manager.logs(projectId: 1, name: "api").contains { $0.text == "web-up" })
        await manager.stopAll()
    }

    @Test func refusesADuplicateActiveName() async throws {
        try await manager.start(projectId: 1, name: "web", command: "sleep 30", directory: folder, branch: "main", port: nil)
        await #expect(throws: AppInstanceError.alreadyRunning("web")) {
            try await manager.start(projectId: 1, name: "web", command: "sleep 30", directory: folder, branch: "main", port: nil)
        }
        try await manager.start(projectId: 2, name: "web", command: "sleep 30", directory: folder, branch: "main", port: nil)
        try await manager.stop(projectId: 1, name: "web")
        let again = try await manager.start(projectId: 1, name: "web", command: "sleep 30", directory: folder, branch: "main", port: nil)
        #expect(again.state == .starting)
        #expect(manager.instances(projectId: 1).count == 1)
        await manager.stopAll()
    }

    @Test func refusesAMissingCommandOrName() async throws {
        await #expect(throws: AppInstanceError.missingCommand) {
            try await manager.start(projectId: 1, name: "web", command: "  ", directory: folder, branch: "main", port: nil)
        }
        await #expect(throws: AppInstanceError.missingName) {
            try await manager.start(projectId: 1, name: "", command: "sleep 1", directory: folder, branch: "main", port: nil)
        }
        #expect(manager.instances(projectId: 1).isEmpty)
    }

    @Test func stopKillsTheWholeProcessGroup() async throws {
        try await manager.start(projectId: 1, name: "web", command: "sleep 30 & sleep 30 & trap '' TERM; wait", directory: folder, branch: "main", port: nil)
        let group = try #require(manager.processGroup(projectId: 1, name: "web"))
        #expect(Self.isGroupAlive(group))
        let stopped = try await manager.stop(projectId: 1, name: "web")
        #expect(stopped.state == .stopped)
        #expect(stopped.exitCode == nil)
        #expect(await eventually(.seconds(3)) { !Self.isGroupAlive(group) })
        #expect(manager.processGroup(projectId: 1, name: "web") == nil)
    }

    @Test func stopRefusesAnUnknownName() async throws {
        await #expect(throws: AppInstanceError.unknown("ghost")) {
            try await manager.stop(projectId: 1, name: "ghost")
        }
        #expect(throws: AppInstanceError.unknown("ghost")) {
            try manager.logs(projectId: 1, name: "ghost")
        }
    }

    @Test func logsReturnTheLastLinesOldestFirst() async throws {
        try await manager.start(projectId: 1, name: "web", command: "for i in 1 2 3 4 5; do echo line-$i; done; echo oops >&2; exit 3", directory: folder, branch: "main", port: nil)
        #expect(await eventually { manager.instance(projectId: 1, name: "web")?.state == .failed })
        let all = try manager.logs(projectId: 1, name: "web").map(\.text)
        let printed = all.filter { $0.hasPrefix("line-") }
        #expect(printed == ["line-1", "line-2", "line-3", "line-4", "line-5"])
        let lastTwo = try manager.logs(projectId: 1, name: "web", limit: 2)
        #expect(lastTwo.count == 2)
        #expect(lastTwo.last?.text == "exited with code 3")
        #expect(lastTwo.last?.isError == true)
        let instance = try #require(manager.instance(projectId: 1, name: "web"))
        #expect(instance.exitCode == 3)
        #expect(instance.error == "Exited with code 3.")
    }

    @Test func publishesEveryChangeForItsProject() async throws {
        try await manager.start(projectId: 7, name: "web", command: "sleep 30", directory: folder, branch: "feature", port: nil)
        #expect(events.changes.last?.0 == 7)
        #expect(events.changes.last?.1.map(\.state) == [.starting])
        #expect(events.changes.last?.1.first?.branch == "feature")
        #expect(await eventually { events.changes.last?.1.first?.state == .running })
        try await manager.start(projectId: 7, name: "api", command: "sleep 30", directory: folder, branch: "feature", port: nil)
        #expect(events.changes.last?.1.map(\.name) == ["web", "api"])
        try await manager.stop(projectId: 7, name: "web")
        #expect(await eventually { events.changes.last?.1.first { $0.name == "web" }?.state == .stopped })
        #expect(events.changes.allSatisfy { $0.0 == 7 })
        let states = events.changes.compactMap { $0.1.first { $0.name == "web" }?.state }
        #expect(states.contains(.starting) && states.contains(.running) && states.contains(.stopped))
        await manager.stopAll()
        #expect(events.changes.last?.1.allSatisfy { $0.state == .stopped } == true)
    }

    @Test func publishesWhenAnInstanceExitsOnItsOwn() async throws {
        try await manager.start(projectId: 3, name: "job", command: "exit 0", directory: folder, branch: "main", port: nil)
        #expect(await eventually { events.changes.last?.1.first?.state == .stopped })
        #expect(events.changes.last?.1.first?.exitCode == 0)
    }

    @Test func stopAllEndsEveryGroup() async throws {
        try await manager.start(projectId: 1, name: "web", command: "sleep 30", directory: folder, branch: "main", port: nil)
        try await manager.start(projectId: 2, name: "api", command: "trap '' TERM; sleep 30 & wait", directory: folder, branch: "main", port: nil)
        let groups = [manager.processGroup(projectId: 1, name: "web"), manager.processGroup(projectId: 2, name: "api")].compactMap(\.self)
        #expect(groups.count == 2)
        await manager.stopAll()
        #expect(await eventually(.seconds(3)) { groups.allSatisfy { !Self.isGroupAlive($0) } })
        #expect(manager.instances(projectId: 1).first?.state == .stopped)
        #expect(manager.instances(projectId: 2).first?.state == .stopped)
    }

    @Test func passesThePortAndRunsInTheDirectory() async throws {
        try await manager.start(projectId: 1, name: "web", command: "echo port=$PORT; pwd; sleep 30", directory: folder, branch: "main", port: 4321)
        #expect(await eventually { (try? manager.logs(projectId: 1, name: "web"))?.contains { $0.text == "port=4321" } == true })
        let real = folder.resolvingSymlinksInPath().path
        #expect(await eventually { (try? manager.logs(projectId: 1, name: "web"))?.contains { URL(fileURLWithPath: $0.text).resolvingSymlinksInPath().path == real } == true })
        await manager.stopAll()
    }

    @Test func encodesTheFrozenJSONShape() throws {
        let instance = AppInstance(projectId: 4, name: "web", command: "npm run dev", directory: "/tmp/x", branch: "main", state: .running, ports: [5173], startedAt: Date(timeIntervalSince1970: 0))
        let data = try CommandCoding.encoder.encode(instance)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["projectId"] as? Int == 4)
        #expect(object["state"] as? String == "running")
        #expect(object["ports"] as? [Int] == [5173])
        #expect(object["startedAt"] as? String == "1970-01-01T00:00:00Z")
        let wire = try ProtocolMessage.encode(.event(.appInstances(projectId: 4, instances: [instance])))
        let root = try #require(JSONSerialization.jsonObject(with: wire) as? [String: Any])
        let event = try #require(((root["event"] as? [String: Any])?["_0"] as? [String: Any])?["app.instances"] as? [String: Any])
        #expect(event["projectId"] as? Int == 4)
        #expect((event["instances"] as? [[String: Any]])?.first?["name"] as? String == "web")
        guard case .event(.appInstances(let projectId, let instances)) = try ProtocolMessage.decode(wire) else {
            Issue.record("The event didn’t decode")
            return
        }
        #expect(projectId == 4)
        #expect(instances == [instance])
    }

    @Test func reportsFrameworkMemoryAndTheNewestLine() async throws {
        let started = try await manager.start(projectId: 1, name: "web", command: "echo first; echo; echo newest; echo; sleep 30; : vite", directory: folder, branch: "main", port: nil)
        #expect(started.framework == "Vite")
        #expect(await eventually { manager.instance(projectId: 1, name: "web")?.lastLog?.text == "newest" })
        #expect(await eventually { (manager.instance(projectId: 1, name: "web")?.memoryBytes ?? 0) > 0 })
        #expect(await eventually {
            let instance = events.changes.last?.1.first
            return instance?.lastLog?.text == "newest" && (instance?.memoryBytes ?? 0) > 0
        })
        let stopped = try await manager.stop(projectId: 1, name: "web")
        #expect(stopped.memoryBytes == nil)
        #expect(stopped.lastLog?.text == "newest")
        try? await Task.sleep(for: .milliseconds(200))
        #expect(manager.instance(projectId: 1, name: "web")?.memoryBytes == nil)
    }

    @Test func memoryCoversTheWholeProcessGroup() async throws {
        try await manager.start(projectId: 1, name: "web", command: "sleep 30 & sleep 30 & wait", directory: folder, branch: "main", port: nil)
        let group = try #require(manager.processGroup(projectId: 1, name: "web"))
        #expect(await eventually { ListeningPorts.pids(inGroup: group).count >= 3 })
        var leader = proc_taskinfo()
        let size = Int32(MemoryLayout<proc_taskinfo>.size)
        #expect(proc_pidinfo(group, PROC_PIDTASKINFO, 0, &leader, size) == size)
        #expect(try #require(ProcessGroup.residentBytes(group)) > Int64(leader.pti_resident_size))
        await manager.stopAll()
        #expect(ProcessGroup.residentBytes(group) == nil)
    }

    @Test func aChattyAppPublishesDetailsOncePerInterval() async throws {
        try await manager.start(projectId: 1, name: "web", command: "while true; do echo tick-$RANDOM; sleep 0.02; done", directory: folder, branch: "main", port: nil)
        #expect(await eventually { events.changes.count >= 6 })
        await manager.stopAll()
        var detailEvents = 0
        for index in events.changes.indices.dropFirst() {
            let isDetailOnly = events.changes[index].1.map(\.withoutLiveDetails) == events.changes[index - 1].1.map(\.withoutLiveDetails)
            guard isDetailOnly else { continue }
            detailEvents += 1
            #expect(events.times[index] - events.times[index - 1] >= Self.detailInterval)
        }
        #expect(detailEvents >= 3)
    }

    @Test func stateChangesDoNotWaitForTheDetailInterval() async throws {
        manager.detailPublishInterval = .seconds(60)
        try await manager.start(projectId: 1, name: "web", command: "echo up; sleep 30", directory: folder, branch: "main", port: nil)
        #expect(await eventually { manager.instance(projectId: 1, name: "web")?.lastLog != nil })
        #expect(await eventually { events.changes.last?.1.first?.state == .running })
        try await manager.stop(projectId: 1, name: "web")
        #expect(await eventually { events.changes.last?.1.first?.state == .stopped })
        #expect(events.changes.last?.1.first?.lastLog?.text == "up")
    }

    @Test func stoppedAndFailedInstancesStayListedUntilTheProjectCloses() async throws {
        try await manager.start(projectId: 1, name: "web", command: "sleep 30", directory: folder, branch: "main", port: nil)
        try await manager.start(projectId: 1, name: "job", command: "exit 3", directory: folder, branch: "main", port: nil)
        try await manager.start(projectId: 1, name: "live", command: "sleep 30", directory: folder, branch: "main", port: nil)
        try await manager.start(projectId: 2, name: "other", command: "exit 0", directory: folder, branch: "main", port: nil)
        try await manager.stop(projectId: 1, name: "web")
        #expect(await eventually { manager.instance(projectId: 1, name: "job")?.state == .failed })
        #expect(await eventually { manager.instance(projectId: 2, name: "other")?.state == .stopped })
        #expect(manager.instances(projectId: 1).map(\.name) == ["web", "job", "live"])
        #expect(manager.instances(projectId: 1).prefix(2).map(\.state) == [.stopped, .failed])

        manager.forgetInactive(projectId: 1)
        #expect(manager.instances(projectId: 1).map(\.name) == ["live"])
        #expect(events.changes.last?.1.map(\.name) == ["live"])
        #expect(manager.instances(projectId: 2).map(\.name) == ["other"])
        await manager.stopAll()
    }

    @Test func restartKeepsTheCommandAndPort() async throws {
        try await manager.start(projectId: 1, name: "web", command: "echo port=$PORT; sleep 30", directory: folder, branch: "main", port: 4321)
        try await manager.start(projectId: 1, name: "api", command: "sleep 30", directory: folder, branch: "main", port: nil)
        let first = try #require(manager.processGroup(projectId: 1, name: "web"))

        let restarted = try await manager.restart(projectId: 1, name: "web")
        #expect(restarted.state == .starting)
        #expect(restarted.command == "echo port=$PORT; sleep 30")
        #expect(restarted.directory == folder.path)
        #expect(restarted.branch == "main")
        #expect(!Self.isGroupAlive(first))
        #expect(manager.processGroup(projectId: 1, name: "web") != first)
        #expect(await eventually { manager.instance(projectId: 1, name: "web")?.lastLog?.text == "port=4321" })
        #expect(manager.instances(projectId: 1).map(\.name) == ["web", "api"])

        try await manager.stop(projectId: 1, name: "web")
        #expect(try await manager.restart(projectId: 1, name: "web").state == .starting)
        #expect(await eventually { manager.instance(projectId: 1, name: "web")?.lastLog?.text == "port=4321" })
        await manager.stopAll()
    }

    @Test func restartRefusesAnUnknownName() async throws {
        await #expect {
            try await manager.restart(projectId: 1, name: "ghost")
        } throws: { $0.localizedDescription == "No app named ghost" }
    }

    @Test func encodesTheNewFieldsAndDecodesOlderJSON() throws {
        let line = AppLogLine(date: Date(timeIntervalSince1970: 0), text: "ready", isError: false)
        let instance = AppInstance(projectId: 4, name: "web", command: "vite", directory: "/tmp/x", state: .running, framework: "Vite", memoryBytes: 5_000_000_000, lastLog: line)
        let data = try CommandCoding.encoder.encode(instance)
        let object = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(object["framework"] as? String == "Vite")
        #expect(object["memoryBytes"] as? Int64 == 5_000_000_000)
        #expect((object["lastLog"] as? [String: Any])?["text"] as? String == "ready")
        #expect(try CommandCoding.decoder.decode(AppInstance.self, from: data) == instance)

        let older = Data(#"{"projectId":4,"name":"web","command":"vite","directory":"/tmp/x","state":"stopped","ports":[]}"#.utf8)
        let decoded = try CommandCoding.decoder.decode(AppInstance.self, from: older)
        #expect(decoded.framework == nil && decoded.memoryBytes == nil && decoded.lastLog == nil)
    }
}

@MainActor
@Suite(.serialized) struct AppInstanceHostTests {
    @Test func aClientRestartsAppsAndSeesThemUntilTheProjectCloses() async throws {
        try await AppToolsTests().withHarness { h in
            let client = try await h.connectedClient()
            defer { client.stop() }
            let projectID = try #require(try await client.send(ProjectCommands.Open(path: h.repo.root.path)).id)
            let command = "echo port=$PORT; sleep 30; : vite"
            _ = try await client.send(AppCommands.Start(projectID: projectID, name: "web", command: command, port: 4567))
            let first = try #require(h.host.apps.processGroup(projectId: projectID, name: "web"))
            try await waitUntil { h.host.apps.instance(projectId: projectID, name: "web")?.lastLog != nil }
            try await waitUntil { (h.host.apps.instance(projectId: projectID, name: "web")?.memoryBytes ?? 0) > 0 }
            let listed = try #require(try await client.send(AppCommands.List(projectID: projectID)).first)
            #expect(listed.framework == "Vite")
            #expect((listed.memoryBytes ?? 0) > 0)
            #expect(listed.lastLog?.text == "port=4567")

            let restarted = try await client.send(AppCommands.Restart(projectID: projectID, name: "web"))
            #expect(restarted.state == .starting)
            #expect(restarted.command == command)
            #expect(restarted.branch == listed.branch)
            #expect(!AppInstanceManagerTests.isGroupAlive(first))
            try await waitUntil { h.host.apps.instance(projectId: projectID, name: "web")?.lastLog?.text == "port=4567" }

            _ = try await client.send(AppCommands.Stop(projectID: projectID, name: "web"))
            #expect(try await client.send(AppCommands.List(projectID: projectID)).map(\.state) == [.stopped])
            #expect(try await client.send(AppCommands.Restart(projectID: projectID, name: "web")).state == .starting)
            _ = try await client.send(AppCommands.Stop(projectID: projectID, name: "web"))

            do {
                _ = try await client.send(AppCommands.Restart(projectID: projectID, name: "ghost"))
                Issue.record("Expected an unknown name to fail")
            } catch let failure as CommandFailure {
                #expect(failure.message == "No app named ghost")
            }

            _ = try await client.send(ProjectCommands.Close(projectID: projectID))
            #expect(try await client.send(AppCommands.List(projectID: projectID)).isEmpty)
        }
    }

    @Test func theLastLogHidesSecretValues() async throws {
        let store = InMemoryProjectEnvironmentStore()
        let h = try await DaemonHarness.make(mode: "normal", projectEnvironment: store)
        defer { Task { await h.cleanUp() } }
        let projectID = try #require(try h.host.database.openProject(at: h.repo.root).id)
        try store.set("s3cret-value", name: "API_TOKEN", projectId: projectID)
        _ = try await h.host.startApp(projectId: projectID, name: "web", command: "echo \"token $API_TOKEN\"; sleep 30", directory: nil, port: nil)
        try await waitUntil { h.host.apps.instance(projectId: projectID, name: "web")?.lastLog != nil }
        #expect(h.host.apps.instance(projectId: projectID, name: "web")?.lastLog?.text == "token [redacted:API_TOKEN]")
        _ = try await h.host.stopApp(projectId: projectID, name: "web")
    }
}
