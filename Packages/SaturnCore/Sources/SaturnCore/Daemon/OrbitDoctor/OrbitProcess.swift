import Darwin
import Foundation

public enum OrbitProcessError: LocalizedError {
    case notOrbit(Int32)
    case stillRunning(Int32)

    public var errorDescription: String? {
        switch self {
        case .notOrbit(let pid): "Process \(pid) isn’t Orbit, so Saturn left it alone."
        case .stillRunning(let pid): "Orbit (pid \(pid)) kept running after it was asked to stop."
        }
    }
}

public enum OrbitProcess {
    public static var ownPID: Int32 { getpid() }

    public static func executablePath(of pid: Int32) -> String? {
        guard pid > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    public static func executableName(of pid: Int32) -> String? {
        executablePath(of: pid).map { ($0 as NSString).lastPathComponent }
    }

    public static func isOrbit(_ pid: Int32) -> Bool {
        pid > 1 && pid != ownPID && executableName(of: pid) == OrbitDoctor.daemonExecutableName
    }

    public static func isAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    public static func terminate(pid: Int32, grace: Duration = .seconds(5)) async throws {
        guard isOrbit(pid) else { throw OrbitProcessError.notOrbit(pid) }
        kill(pid, SIGTERM)
        if await waitForExit(pid, timeout: grace) { return }
        guard isOrbit(pid) else { return }
        kill(pid, SIGKILL)
        if await waitForExit(pid, timeout: .seconds(2)) { return }
        throw OrbitProcessError.stillRunning(pid)
    }

    static func waitForExit(_ pid: Int32, timeout: Duration) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while isAlive(pid) {
            guard ContinuousClock.now < deadline else { return false }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return true
    }

    public static func peerPID(socketPath: String) -> Int32? {
        guard let socket = try? UnixSocket.connect(path: socketPath) else { return nil }
        defer { close(socket) }
        var pid: pid_t = 0
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0, pid > 0 else { return nil }
        return pid
    }

    public enum LockHolderStatus: Sendable, Equatable {
        case held(pid: Int32?)
        case unlocked
        case missing
    }

    public static func lockHolderStatus(of lockFile: URL) -> LockHolderStatus {
        let descriptor = open(lockFile.path, O_RDONLY | O_CLOEXEC)
        guard descriptor >= 0 else {
            return errno == ENOENT ? .missing : .unlocked
        }
        defer { close(descriptor) }
        if flock(descriptor, LOCK_EX | LOCK_NB) == 0 {
            flock(descriptor, LOCK_UN)
            return .unlocked
        }
        guard errno == EWOULDBLOCK else { return .unlocked }
        var buffer = [UInt8](repeating: 0, count: 32)
        let count = pread(descriptor, &buffer, buffer.count, 0)
        guard count > 0 else { return .held(pid: nil) }
        let text = String(decoding: buffer[0..<count], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let pid = Int32(text).flatMap { $0 > 0 ? $0 : nil }
        return .held(pid: pid)
    }

    public static func runningOrbitPIDs() -> [Int32] {
        let estimated = proc_listallpids(nil, 0)
        guard estimated > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimated) * 2)
        let bytes = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        guard bytes > 0 else { return [] }
        let count = Int(bytes) / MemoryLayout<pid_t>.size
        var matches: [Int32] = []
        let selfPID = ownPID
        for index in 0..<count {
            let pid = pids[index]
            guard pid > 1, pid != selfPID, executableName(of: pid) == OrbitDoctor.daemonExecutableName else { continue }
            matches.append(pid)
        }
        return matches.sorted()
    }

    static func process(_ pid: Int32, holdsFileWithDevice device: UInt32, inode: UInt64) -> Bool? {
        let bufferSize = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard bufferSize > 0 else { return nil }
        let count = Int(bufferSize) / MemoryLayout<proc_fdinfo>.size
        var fds = [proc_fdinfo](repeating: proc_fdinfo(), count: count)
        let actual = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, &fds, bufferSize)
        guard actual > 0 else { return nil }
        let fdCount = Int(actual) / MemoryLayout<proc_fdinfo>.size
        for index in 0..<fdCount {
            guard fds[index].proc_fdtype == PROX_FDTYPE_VNODE else { continue }
            var vnodeInfo = vnode_fdinfowithpath()
            let size = proc_pidfdinfo(
                pid, fds[index].proc_fd, PROC_PIDFDVNODEPATHINFO, &vnodeInfo,
                Int32(MemoryLayout<vnode_fdinfowithpath>.size)
            )
            if size > 0,
               vnodeInfo.pvip.vip_vi.vi_stat.vst_dev == device,
               vnodeInfo.pvip.vip_vi.vi_stat.vst_ino == inode {
                return true
            }
        }
        return false
    }

    public static func databaseHolders(paths: AppPaths) async -> [Int32] {
        let lockFile = InstanceLock.lockFile(in: paths)
        var lockStatus = lockHolderStatus(of: lockFile)
        if case .held(pid: nil) = lockStatus {
            try? await Task.sleep(for: .milliseconds(5))
            lockStatus = lockHolderStatus(of: lockFile)
        }

        var result: Set<Int32> = []
        var needsLsofFallback = false
        switch lockStatus {
        case .held(pid: let pid?):
            result.insert(pid)
        case .held(pid: nil):
            needsLsofFallback = true
        case .unlocked, .missing:
            break
        }

        var targetStat = stat()
        if stat(paths.database.path, &targetStat) == 0 {
            let device = UInt32(bitPattern: targetStat.st_dev)
            let inode = targetStat.st_ino
            for pid in runningOrbitPIDs() where !result.contains(pid) {
                switch process(pid, holdsFileWithDevice: device, inode: inode) {
                case true: result.insert(pid)
                case false: continue
                case nil: needsLsofFallback = true
                }
            }
            if needsLsofFallback {
                result.formUnion(await holders(of: paths.database))
            }
        }
        return result.sorted()
    }

    public static func holders(of file: URL) async -> [Int32] {
        await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/lsof")
            process.arguments = ["-t", "-w", "--", file.path]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            guard (try? process.run()) != nil else { return [] }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline).compactMap { Int32($0) }
        }.value
    }

    static let probeClientID = UUID(uuidString: "0B17D0C7-0000-4000-8000-000000000000")!

    public static func answersHello(socketPath: String, timeout: Duration) async -> Bool {
        guard let socket = try? UnixSocket.connect(path: socketPath) else { return false }
        let channel = LineChannel(socket: socket)
        guard (try? channel.send(.hello(Hello(clientID: probeClientID)))) != nil else {
            channel.close()
            return false
        }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                for await line in channel.lines {
                    switch try? ProtocolMessage.decode(line) {
                    case .welcome, .refused: return true
                    default: continue
                    }
                }
                return false
            }
            group.addTask {
                try? await Task.sleep(for: timeout)
                return false
            }
            let answered = await group.next() ?? false
            try? channel.send(.bye)
            channel.close()
            group.cancelAll()
            return answered
        }
    }
}

extension AppPaths {
    public var orbitExits: URL { root.appending(path: "orbit-exits.json") }
}

public struct OrbitExitLog: Sendable {
    public let file: URL
    public var limit = 20

    public init(paths: AppPaths) {
        file = paths.orbitExits
    }

    public func exits() -> [Date] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        return (try? JSONDecoder().decode([Date].self, from: data)) ?? []
    }

    public func record(_ date: Date = Date()) {
        let all = Array((exits() + [date]).suffix(limit))
        try? JSONEncoder().encode(all).write(to: file, options: .atomic)
    }
}

public struct LocalOrbitProbes: OrbitProbes {
    public let paths: AppPaths
    public let bundled: DaemonBuild?
    public let agentState: @Sendable () async -> LaunchAgentState?
    public let busy: @Sendable () async -> Int
    public var ownPID: Int32 { OrbitProcess.ownPID }

    public init(paths: AppPaths, bundled: DaemonBuild?, agentState: @escaping @Sendable () async -> LaunchAgentState?, busy: @escaping @Sendable () async -> Int) {
        self.paths = paths
        self.bundled = bundled
        self.agentState = agentState
        self.busy = busy
    }

    public func socketFileExists() async -> Bool { FileManager.default.fileExists(atPath: paths.daemonSocket.path) }

    public func isListening() async -> Bool {
        guard let socket = try? UnixSocket.connect(path: paths.daemonSocket.path) else { return false }
        close(socket)
        return true
    }

    public func daemonPID() async -> Int32? { OrbitProcess.peerPID(socketPath: paths.daemonSocket.path) }
    public func answersHello(timeout: Duration) async -> Bool { await OrbitProcess.answersHello(socketPath: paths.daemonSocket.path, timeout: timeout) }
    public func runningBuild() async -> DaemonBuild? { DaemonBuild.running(paths: paths) }
    public func bundledBuild() async -> DaemonBuild? { bundled }
    public func busyCount() async -> Int { await busy() }
    public func launchAgentState() async -> LaunchAgentState? { await agentState() }
    public func databaseHolderPIDs() async -> [Int32] { await OrbitProcess.databaseHolders(paths: paths) }
    public func executableName(of pid: Int32) async -> String? { OrbitProcess.executableName(of: pid) }
    public func recentExits() async -> [Date] { OrbitExitLog(paths: paths).exits() }

    public func logTail() async -> String {
        guard let handle = try? FileHandle(forReadingFrom: paths.daemonLog) else { return "" }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        try? handle.seek(toOffset: size > 4096 ? size - 4096 : 0)
        let log = String(decoding: handle.readDataToEndOfFile(), as: UTF8.self)
        return log.split(separator: "\n", omittingEmptySubsequences: true).suffix(12).joined(separator: "\n")
    }

    public func now() -> Date { Date() }
}
