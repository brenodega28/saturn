import Darwin
import Foundation

extension AgentRuntime {
    public func stopHolders(ofWorktree worktree: URL, timeout: Duration = .seconds(5)) async {
        await stopSessions(inWorktree: worktree, timeout: timeout)
        await WorktreeProcesses.terminate(inside: worktree, timeout: timeout)
    }

    func stopSessions(inWorktree worktree: URL, timeout: Duration) async {
        let target = realPath(of: worktree)
        let holders = loadedSessions.filter { session in
            guard session.hasProcess, let path = session.agent.worktreeURL else { return false }
            return WorktreeProcesses.path(realPath(of: path), isInside: target)
        }
        await end(holders, timeout: timeout)
    }

    func end(_ sessions: [AgentSession], timeout: Duration) async {
        let holders = sessions.filter(\.hasProcess)
        guard !holders.isEmpty else { return }
        holders.forEach { $0.stop() }
        let deadline = ContinuousClock.now + timeout
        while holders.contains(where: \.hasProcess), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        let stragglers = holders.filter(\.hasProcess).compactMap { $0.markInterrupted(detail: "Saturn stopped this agent to rebuild its worktree.") }
        let killDeadline = ContinuousClock.now + .seconds(1)
        while stragglers.contains(where: \.isRunning), ContinuousClock.now < killDeadline {
            try? await Task.sleep(for: .milliseconds(20))
        }
        stragglers.filter(\.isRunning).forEach { $0.kill() }
    }
}

enum WorktreeProcesses {
    static func terminate(inside worktree: URL, timeout: Duration) async {
        let target = realPath(of: worktree)
        let pids = processes(inside: target)
        guard !pids.isEmpty else { return }
        pids.forEach { kill($0, SIGTERM) }
        let deadline = ContinuousClock.now + timeout
        while pids.contains(where: isAlive), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        pids.filter(isAlive).forEach { kill($0, SIGKILL) }
    }

    static func processes(inside target: String) -> [pid_t] {
        let own = getpid()
        return allProcessIDs().filter { pid in
            guard pid > 0, pid != own, let directory = workingDirectory(of: pid) else { return false }
            return path(directory, isInside: target)
        }
    }

    static func path(_ path: String, isInside target: String) -> Bool {
        path == target || path.hasPrefix(target + "/")
    }

    static func workingDirectory(of pid: pid_t) -> String? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
        return path.isEmpty ? nil : path
    }

    private static func allProcessIDs() -> [pid_t] {
        let estimate = proc_listallpids(nil, 0)
        guard estimate > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(estimate) + 64)
        let count = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard count > 0 else { return [] }
        return Array(pids.prefix(Int(count)))
    }

    private static func isAlive(_ pid: pid_t) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }
}
