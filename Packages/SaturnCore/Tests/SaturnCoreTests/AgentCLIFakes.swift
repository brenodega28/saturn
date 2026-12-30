import Foundation
import Synchronization
@testable import SaturnCore

struct FakeAgentCLI {
    enum UpdateBehavior: String {
        case bump, slowBump, hang, fail
    }

    let directory: URL
    let provider: AgentCLI.Provider

    var executable: URL { directory.appending(path: provider.command) }
    var install: AgentCLIInstall { AgentCLIInstall(provider: provider, executable: executable) }

    static func make(_ provider: AgentCLI.Provider, version: String, next: String = "", update: UpdateBehavior = .bump, in directory: URL? = nil) throws -> FakeAgentCLI {
        let directory = directory ?? DaemonTestPaths.shortDirectory("fa")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let fake = FakeAgentCLI(directory: directory, provider: provider)
        let suffix = provider == .claude ? " (Claude Code)" : ""
        let script = """
        #!/bin/sh
        dir="$(dirname "$0")"
        name="\(provider.command)"
        case "$1" in
          --version) printf '%s\(suffix)\\n' "$(cat "$dir/$name.version")" ;;
          update)
            behavior="$(cat "$dir/$name.update")"
            case "$behavior" in
              hang) exec sleep 30 ;;
              fail) printf '\\033[31mChecking for updates\\033[0m\\n'; echo "Error: couldn't reach the update server" >&2; exit 3 ;;
              slowBump) sleep 1 ;;
            esac
            old="$(cat "$dir/$name.version")"
            cp "$dir/$name.next" "$dir/$name.version"
            echo "Successfully updated from $old to $(cat "$dir/$name.next")" ;;
          *) echo "unexpected arguments: $*" >&2; exit 64 ;;
        esac
        """
        try script.write(to: fake.executable, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fake.executable.path)
        try fake.setVersion(version)
        try fake.setNext(next)
        try fake.setUpdate(update)
        return fake
    }

    func setVersion(_ version: String) throws { try write(version, "version") }
    func setNext(_ version: String) throws { try write(version, "next") }
    func setUpdate(_ behavior: UpdateBehavior) throws { try write(behavior.rawValue, "update") }

    private func write(_ text: String, _ kind: String) throws {
        try text.write(to: directory.appending(path: "\(provider.command).\(kind)"), atomically: true, encoding: .utf8)
    }

    func delete() {
        try? FileManager.default.removeItem(at: directory)
    }
}

final class StubLatestVersions: LatestVersionSource {
    private let state: Mutex<(versions: [AgentCLI.Provider: String], calls: Int)>

    init(_ versions: [AgentCLI.Provider: String]) {
        state = Mutex((versions, 0))
    }

    var calls: Int { state.withLock { $0.calls } }

    func set(_ provider: AgentCLI.Provider, _ version: String?) {
        state.withLock { $0.versions[provider] = version }
    }

    func latestVersion(of provider: AgentCLI.Provider) async -> String? {
        state.withLock { state in
            state.calls += 1
            return state.versions[provider]
        }
    }
}

final class AgentCLIClock: Sendable {
    private let current = Mutex(Date(timeIntervalSince1970: 1_800_000_000))

    var now: Date { current.withLock { $0 } }

    func advance(by interval: TimeInterval) {
        current.withLock { $0 = $0.addingTimeInterval(interval) }
    }
}

final class AgentCLIEventLog: Sendable {
    private let events = Mutex<[[AgentCLI]]>([])

    var all: [[AgentCLI]] { events.withLock { $0 } }

    func record(_ agents: [AgentCLI]) {
        events.withLock { $0.append(agents) }
    }

    func states(of provider: AgentCLI.Provider) -> [AgentCLI.State] {
        all.compactMap { $0.first { $0.provider == provider }?.state }
    }
}

func untilTrue(
    timeout: Duration = .seconds(10), isolation: isolated (any Actor)? = #isolation, _ condition: () async -> Bool
) async throws {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if await condition() { return }
        try await Task.sleep(for: .milliseconds(20))
    }
    struct TimedOut: Error {}
    throw TimedOut()
}
