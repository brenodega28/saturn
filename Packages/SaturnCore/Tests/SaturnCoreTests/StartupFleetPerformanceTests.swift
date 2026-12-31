import Darwin
import Foundation
import Synchronization
import Testing
@testable import SaturnCore

@Suite(.serialized) struct StartupFleetPerformanceTests {
    @Test func systemMachineProbeFactsLatency() async {
        let probe = SystemMachineProbe()
        let start = ContinuousClock.now
        let facts = await probe.facts()
        let elapsed = ContinuousClock.now - start
        let ms = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        print(String(format: "[BENCH] SystemMachineProbe.facts: %.2f ms | kind=%@ model=%@ os=%@ ifaces=%d",
                     ms, String(describing: facts.kind), facts.model, facts.os, facts.interfaceNames.count))
        #expect(!facts.model.isEmpty)
        #expect(facts.memoryBytes > 0)
        #expect(facts.os.hasPrefix("macOS "))
    }

    @Test func systemMachineProbeNativeHardwareHelpers() {
        #expect(SystemMachineProbe.machineName(fromModelIdentifier: "MacBookPro18,1") == "MacBook Pro")
        #expect(SystemMachineProbe.machineName(fromModelIdentifier: "MacBookAir10,1") == "MacBook Air")
        #expect(SystemMachineProbe.machineName(fromModelIdentifier: "Macmini9,1") == "Mac mini")
        #expect(SystemMachineProbe.machineName(fromModelIdentifier: "MacPro7,1") == "Mac Pro")
        #expect(SystemMachineProbe.machineName(fromModelIdentifier: "iMac21,1") == "iMac")
        #expect(SystemMachineProbe.machineName(fromModelIdentifier: "Mac17,9") == "Mac17,9")
        #expect(SystemMachineProbe.machineName(fromModelIdentifier: "") == nil)
        #expect(SystemMachineProbe.sysctlString("hw.model") != nil)
        #expect(SystemMachineProbe.sysctlString("machdep.cpu.brand_string") != nil)
    }

    @Test func orbitLockHolderStatusDetectsMissingUnlockedAndHeld() throws {
        let dir = DaemonTestPaths.shortDirectory("odlock")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let paths = AppPaths(root: dir)
        let lockFile = InstanceLock.lockFile(in: paths)

        #expect(OrbitProcess.lockHolderStatus(of: lockFile) == .missing)

        let lock = try InstanceLock.acquire(paths: paths)
        #expect(OrbitProcess.lockHolderStatus(of: lockFile) == .held(pid: getpid()))

        lock.release()
        #expect(OrbitProcess.lockHolderStatus(of: lockFile) == .unlocked)
    }

    @Test func theProcessListReachesTheOldestProcesses() {
        let pids = OrbitProcess.allProcessIDs()
        #expect(pids.contains(1))
        #expect(pids.contains(getpid()))
        #expect(pids.allSatisfy { $0 > 0 })
    }

    @Test func probingTheLockNeverStopsADaemonFromTakingIt() async throws {
        let dir = DaemonTestPaths.shortDirectory("odprobe")
        defer { try? FileManager.default.removeItem(at: dir) }
        let paths = AppPaths(root: dir)
        try InstanceLock.acquire(paths: paths).release()
        let lockFile = InstanceLock.lockFile(in: paths)
        let isProbing = Mutex(true)
        let probing = Task.detached {
            while isProbing.withLock({ $0 }) { _ = OrbitProcess.lockHolderStatus(of: lockFile) }
        }
        var refusals = 0
        for _ in 0..<20_000 {
            do { try InstanceLock.acquire(paths: paths).release() } catch { refusals += 1 }
        }
        isProbing.withLock { $0 = false }
        await probing.value
        #expect(refusals == 0)
    }

    @Test func orbitDoctorDiagnoseColdAndWarmLatency() async throws {
        let root = DaemonTestPaths.shortDirectory("odbench")
        defer { try? FileManager.default.removeItem(at: root) }
        let paths = AppPaths(root: root)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        _ = try AppDatabase.open(at: paths.database)

        let probes = LocalOrbitProbes(paths: paths, bundled: nil, agentState: { nil }, busy: { 0 })
        let policy = OrbitDoctor.Policy(helloTimeout: .seconds(1))

        var coldSamples: [Double] = []
        for _ in 0..<3 {
            let t0 = ContinuousClock.now
            let report = await OrbitDoctor.diagnose(probes: probes, policy: policy)
            let dt = ContinuousClock.now - t0
            let ms = Double(dt.components.seconds) * 1000 + Double(dt.components.attoseconds) / 1e15
            coldSamples.append(ms)
            #expect(report.findings.needsStart)
            #expect(report.status(of: .lockedDatabase) == .ok)
        }
        let coldMedian = coldSamples.sorted()[1]
        print(String(format: "[BENCH] OrbitDoctor.diagnose (cold, DB on disk): median=%.2f ms samples=%@", coldMedian, coldSamples.map { String(format: "%.2f", $0) }.joined(separator: ", ")))

        let daemon = Process()
        daemon.executableURL = DaemonTestPaths.saturndExecutable
        daemon.arguments = ["serve", "--data-dir", paths.root.path]
        daemon.standardInput = FileHandle.nullDevice
        daemon.standardOutput = FileHandle.nullDevice
        daemon.standardError = FileHandle.nullDevice
        try daemon.run()
        defer {
            if daemon.isRunning {
                kill(daemon.processIdentifier, SIGCONT)
                kill(daemon.processIdentifier, SIGKILL)
            }
        }
        let ready = await OrbitDoctorRealDaemonTests.waitUntilAnswering(probes)
        #expect(ready)

        var warmSamples: [Double] = []
        for _ in 0..<3 {
            let t0 = ContinuousClock.now
            let report = await OrbitDoctor.diagnose(probes: probes, policy: policy)
            let dt = ContinuousClock.now - t0
            let ms = Double(dt.components.seconds) * 1000 + Double(dt.components.attoseconds) / 1e15
            warmSamples.append(ms)
            #expect(report.isHealthy)
            #expect(report.findings.daemonPID == daemon.processIdentifier)
        }
        let warmMedian = warmSamples.sorted()[1]
        print(String(format: "[BENCH] OrbitDoctor.diagnose (warm, real saturnd): median=%.2f ms samples=%@", warmMedian, warmSamples.map { String(format: "%.2f", $0) }.joined(separator: ", ")))

        // Verify a separate data dir is NOT confused by this running saturnd.
        let otherRoot = DaemonTestPaths.shortDirectory("odother")
        defer { try? FileManager.default.removeItem(at: otherRoot) }
        try FileManager.default.createDirectory(at: otherRoot, withIntermediateDirectories: true)
        let otherPaths = AppPaths(root: otherRoot)
        _ = try AppDatabase.open(at: otherPaths.database)
        let otherHolders = await OrbitProcess.databaseHolders(paths: otherPaths)
        #expect(otherHolders.isEmpty)
    }

    @Test func remoteDaemonInstallerUpToDateProbeCountAndOfflineFleetBadCondition() async throws {
        let dir = DaemonTestPaths.shortDirectory("rdibench")
        defer { try? FileManager.default.removeItem(at: dir) }
        let helpers = DaemonTestPaths.saturndExecutable.deletingLastPathComponent()
        let probeLog = dir.appending(path: "ssh-calls.log")
        let localHash = try #require(RemoteDaemonInstaller(client: SSHClient(destination: "me@healthy1"), helperDirectory: helpers).localHash)
        let versionJSON = DaemonVersion(protocolVersion: SaturnProtocol.version, buildVersion: SaturnProtocol.buildVersion, binaryHash: localHash).json

        let fakeSSH = dir.appending(path: "fake-ssh")
        let script = """
        #!/bin/sh
        dest=""
        for arg in "$@"; do
          case "$arg" in
            *@*) dest="$arg"; break ;;
          esac
        done
        echo "$dest" >> '\(probeLog.path)'
        if [ "$dest" = "me@offline" ]; then
          sleep 2
          echo "ssh: connect to host offline port 22: Operation timed out" >&2
          exit 255
        fi
        sleep 0.15
        cat <<'EOF'
        uid=501
        home=/Users/me
        arch=arm64
        gui=1
        loaded=1
        version=\(versionJSON)
        hash=\(localHash)
        sock=1
        filevault=FileVault is On.
        agents=0
        EOF
        """
        try script.write(to: fakeSSH, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeSSH.path)

        let client = SSHClient(destination: "me@healthy1", executable: fakeSSH, controlDirectory: nil)
        let installer = RemoteDaemonInstaller(client: client, helperDirectory: helpers)
        let t0 = ContinuousClock.now
        let state = try await installer.ensureInstalled()
        let dt = ContinuousClock.now - t0
        let ms = Double(dt.components.seconds) * 1000 + Double(dt.components.attoseconds) / 1e15
        let calls = ((try? String(contentsOf: probeLog, encoding: .utf8)) ?? "").split(separator: "\n").count
        #expect(state.isListening)
        #expect(calls == 1, "Up-to-date listening daemon should only run 1 SSH probe, ran \(calls)")
        print(String(format: "[BENCH] RemoteDaemonInstaller.ensureInstalled (up-to-date listening): %.2f ms | ssh_probes=%d", ms, calls))

        // Bad-condition test: 1 offline host (2,000 ms timeout) + 2 healthy hosts (150 ms RTT)
        // Verify concurrent launch lets BOTH healthy hosts finish before the offline host times out!
        try? FileManager.default.removeItem(at: probeLog)
        let hosts = ["me@offline", "me@healthy1", "me@healthy2"]
        let fleetStart = ContinuousClock.now
        let completionMs = Mutex<[String: Double]>([:])
        await withTaskGroup(of: Void.self) { group in
            for host in hosts {
                group.addTask {
                    let hostClient = SSHClient(destination: host, executable: fakeSSH, controlDirectory: nil)
                    let hostInstaller = RemoteDaemonInstaller(client: hostClient, helperDirectory: helpers)
                    _ = try? await hostInstaller.ensureInstalled()
                    let elapsed = ContinuousClock.now - fleetStart
                    let hostMs = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
                    completionMs.withLock { $0[host] = hostMs }
                }
            }
        }
        let timings = completionMs.withLock { $0 }
        let h1 = try #require(timings["me@healthy1"])
        let h2 = try #require(timings["me@healthy2"])
        let off = try #require(timings["me@offline"])
        let fleetCalls = ((try? String(contentsOf: probeLog, encoding: .utf8)) ?? "").split(separator: "\n")
        print(String(format: "[BENCH] Fleet launch (offline 2s + 2 healthy 150ms): healthy1=%.2f ms, healthy2=%.2f ms, offline=%.2f ms | total_probes=%d",
                     h1, h2, off, fleetCalls.count))
        #expect(h1 < off, "Healthy host 1 was blocked by offline host: \(h1) ms")
        #expect(h2 < off, "Healthy host 2 was blocked by offline host: \(h2) ms")
        #expect(fleetCalls.filter { $0 == "me@healthy1" }.count == 1)
        #expect(fleetCalls.filter { $0 == "me@healthy2" }.count == 1)
    }

    @Test func remoteDaemonInstallerStillReProbesWhenNotYetListening() async throws {
        let dir = DaemonTestPaths.shortDirectory("rdinotlist")
        defer { try? FileManager.default.removeItem(at: dir) }
        let helpers = DaemonTestPaths.saturndExecutable.deletingLastPathComponent()
        let countFile = dir.appending(path: "count")
        let localHash = try #require(RemoteDaemonInstaller(client: SSHClient(destination: "me@starting"), helperDirectory: helpers).localHash)
        let versionJSON = DaemonVersion(protocolVersion: SaturnProtocol.version, buildVersion: SaturnProtocol.buildVersion, binaryHash: localHash).json

        let fakeSSH = dir.appending(path: "fake-ssh")
        let script = """
        #!/bin/sh
        n=0
        if [ -f '\(countFile.path)' ]; then n=$(cat '\(countFile.path)'); fi
        n=$((n + 1))
        echo "$n" > '\(countFile.path)'
        case "$*" in
          *"seq 1 60"*) exit 0 ;;
        esac
        sock=0
        if [ "$n" -ge 3 ]; then sock=1; fi
        cat <<EOF
        uid=501
        home=/Users/me
        arch=arm64
        gui=1
        loaded=1
        version=\(versionJSON)
        hash=\(localHash)
        sock=$sock
        filevault=FileVault is On.
        agents=0
        EOF
        """
        try script.write(to: fakeSSH, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeSSH.path)

        let client = SSHClient(destination: "me@starting", executable: fakeSSH, controlDirectory: nil)
        let installer = RemoteDaemonInstaller(client: client, helperDirectory: helpers)
        let state = try await installer.ensureInstalled()
        #expect(state.isListening)
        let totalCalls = Int((try String(contentsOf: countFile, encoding: .utf8)).trimmingCharacters(in: .whitespacesAndNewlines))
        #expect(totalCalls == 3) // probe (sock=0) + waitUntilListening + final probe (sock=1)
    }

    @Test @MainActor func hugeAccountRefresh25Repos75Worktrees() async throws {
        let root = DaemonTestPaths.shortDirectory("huge25")
        defer { try? FileManager.default.removeItem(at: root) }
        let repoCount = 25
        let worktreesPerRepo = 3

        let claudeLog = root.appending(path: "claude.log")
        let fakeClaude = root.appending(path: "fake-claude")
        let claudeScript = """
        #!/bin/sh
        echo "$*" >> '\(claudeLog.path)'
        sleep 0.25
        echo '[]'
        """
        try claudeScript.write(to: fakeClaude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeClaude.path)

        let gitLog = root.appending(path: "git.log")
        let realGit = try #require(ToolLocator().locate("git"))
        let fakeGit = root.appending(path: "git")
        let gitScript = """
        #!/bin/sh
        echo "$*" >> '\(gitLog.path)'
        exec '\(realGit.path)' "$@"
        """
        try gitScript.write(to: fakeGit, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeGit.path)

        let realGitClient = GitClient(executable: realGit, runner: CommandRunner())
        var repoURLs: [URL] = []
        for i in 0..<repoCount {
            let repo = root.appending(path: "repo-\(i)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: repo, withIntermediateDirectories: true)
            try await realGitClient.run(["init", "-b", "main"], in: repo)
            try await realGitClient.run(["config", "user.email", "bench@example.com"], in: repo)
            try await realGitClient.run(["config", "user.name", "Bench"], in: repo)
            try "hello\n".write(to: repo.appending(path: "README.md"), atomically: true, encoding: .utf8)
            try await realGitClient.run(["add", "README.md"], in: repo)
            try await realGitClient.run(["commit", "-m", "init"], in: repo)
            let mgr = WorktreeManager(repository: repo, git: realGitClient)
            for w in 0..<worktreesPerRepo {
                try await mgr.create(agent: "worker-\(w)", slug: "task-\(w)")
            }
            repoURLs.append(repo)
        }

        let paths = AppPaths(root: root.appending(path: "daemon", directoryHint: .isDirectory))
        var env = ToolLocator().environment()
        env["PATH"] = "\(root.path):\(env["PATH"] ?? "/usr/bin:/bin")"
        var options = HostOptions()
        options.claudeExecutable = fakeClaude
        options.processEnvironment = env
        let host = try await SaturnHost.start(paths: paths, secrets: InMemorySecretStore(), options: options)
        defer { Task { await host.stop() } }

        var projectIDs: [Int64] = []
        for repo in repoURLs {
            let project = try host.database.openProject(at: repo)
            projectIDs.append(try #require(project.id))
        }

        try? FileManager.default.removeItem(at: gitLog)
        try? FileManager.default.removeItem(at: claudeLog)

        let t0 = ContinuousClock.now
        for id in projectIDs {
            let status = try await host.perform(ProjectCommands.Refresh(projectID: id))
            #expect(status.branch == "main")
            #expect(status.worktrees.count == worktreesPerRepo)
        }
        let dt = ContinuousClock.now - t0
        let ms = Double(dt.components.seconds) * 1000 + Double(dt.components.attoseconds) / 1e15
        let gitCalls = ((try? String(contentsOf: gitLog, encoding: .utf8)) ?? "").split(separator: "\n").filter { $0 != "--version" }.count
        let claudeCalls = ((try? String(contentsOf: claudeLog, encoding: .utf8)) ?? "").split(separator: "\n").count
        print(String(format: "[BENCH] Refresh 25 repos / 75 worktrees: %.2f ms | git_spawns=%d | claude_spawns=%d", ms, gitCalls, claudeCalls))
        #expect(gitCalls == repoCount, "Expected 1 git spawn per clean repo, got \(gitCalls)")
        #expect(claudeCalls == 0, "Expected 0 claude spawns when no project plugins enabled, got \(claudeCalls)")
        await host.stop()
    }

    @Test @MainActor func projectWithEnabledPluginsRefreshesCacheAsynchronouslyAndCachesWithinTTL() async throws {
        let root = DaemonTestPaths.shortDirectory("plugttl")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appending(path: "repo", directoryHint: .isDirectory)
        let installPath = root.appending(path: "plugin-install", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: repo.appending(path: ".claude", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: installPath.appending(path: "skills/review", directoryHint: .isDirectory), withIntermediateDirectories: true)
        try "---\nname: review\n---\n".write(to: installPath.appending(path: "skills/review/SKILL.md"), atomically: true, encoding: .utf8)
        try #"{"enabledPlugins":{"demo@market":true}}"#.write(to: repo.appending(path: ".claude/settings.json"), atomically: true, encoding: .utf8)

        let realGit = try #require(ToolLocator().locate("git"))
        let git = GitClient(executable: realGit, runner: CommandRunner())
        try await git.run(["init", "-b", "main"], in: repo)
        try await git.run(["config", "user.email", "test@example.com"], in: repo)
        try await git.run(["config", "user.name", "Test"], in: repo)
        try "hi\n".write(to: repo.appending(path: "README.md"), atomically: true, encoding: .utf8)
        try await git.run(["add", "README.md"], in: repo)
        try await git.run(["commit", "-m", "init"], in: repo)

        let claudeLog = root.appending(path: "claude.log")
        let fakeClaude = root.appending(path: "fake-claude")
        let releaseClaude = root.appending(path: "release-claude")
        let listJSON = #"[{"id":"demo@market","scope":"project","enabled":true,"installPath":"\#(installPath.path)","projectPath":"\#(realPath(of: repo))","projectEnabled":true}]"#
        let claudeScript = """
        #!/bin/sh
        if [ "$1" = "plugin" ] && [ "$2" = "list" ]; then
          echo "$*" >> '\(claudeLog.path)'
          while [ ! -f '\(releaseClaude.path)' ]; do sleep 0.02; done
          echo '\(listJSON)'
          exit 0
        fi
        echo '{}'
        """
        try claudeScript.write(to: fakeClaude, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fakeClaude.path)

        let paths = AppPaths(root: root.appending(path: "daemon", directoryHint: .isDirectory))
        var options = HostOptions()
        options.claudeExecutable = fakeClaude
        let host = try await SaturnHost.start(paths: paths, secrets: InMemorySecretStore(), options: options)
        defer { Task { await host.stop() } }
        let project = try host.database.openProject(at: repo)
        let id = try #require(project.id)

        let status = try await host.perform(ProjectCommands.Refresh(projectID: id))
        #expect(status.branch == "main")
        #expect(host.pluginSkillCache[id] == nil)
        try Data().write(to: releaseClaude)

        // Wait for background plugin refresh to populate pluginSkillCache
        let deadline = ContinuousClock.now + .seconds(30)
        while host.pluginSkillCache[id] != ["demo:review"], ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
        }
        #expect(host.pluginSkillCache[id] == ["demo:review"])

        // Second & third refreshes within TTL should NOT re-spawn claude!
        _ = try await host.perform(ProjectCommands.Refresh(projectID: id))
        _ = try await host.perform(ProjectCommands.Refresh(projectID: id))
        try await Task.sleep(for: .milliseconds(50))
        let claudeCalls = ((try? String(contentsOf: claudeLog, encoding: .utf8)) ?? "").split(separator: "\n").count
        #expect(claudeCalls == 1, "Expected TTL cache to keep claude plugin list calls at 1, got \(claudeCalls)")
        await host.stop()
    }
}
