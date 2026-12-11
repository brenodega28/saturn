import Foundation
import Synchronization

public enum HostCapabilityProbeError: Error, LocalizedError, Equatable {
    case timedOut(seconds: Int)
    case unexpectedOutput

    public var errorDescription: String? {
        switch self {
        case .timedOut(let seconds): "The capability check didn’t finish within \(seconds) seconds."
        case .unexpectedOutput: "The capability check sent back something Saturn couldn’t read."
        }
    }
}

public struct HostCapabilityProbe: Sendable {
    public enum Transport: Sendable {
        case local(CommandRunner)
        case ssh(SSHClient)
    }

    public static let endpoint = "https://github.com"
    public static let defaultTimeout: Duration = .seconds(30)

    public let transport: Transport
    public let timeout: Duration

    public init(transport: Transport, timeout: Duration = HostCapabilityProbe.defaultTimeout) {
        self.transport = transport
        self.timeout = timeout
    }

    public init(project: Project, runner: CommandRunner) {
        if let host = project.host {
            self.init(transport: .ssh(SSHClient(destination: host, runner: runner)))
        } else {
            self.init(transport: .local(runner))
        }
    }

    var host: String? {
        if case .ssh(let client) = transport { return client.destination }
        return nil
    }

    public func probe(now: @escaping @Sendable () -> Date = { .now }) async throws -> HostCapabilities {
        let output = try await Self.withTimeout(timeout) { [transport] in
            switch transport {
            case .local(let runner):
                try await runner.run(URL(fileURLWithPath: "/bin/sh"), ["-c", Self.script, "saturn"]).standardOutput
            case .ssh(let client):
                try await client.run(RemoteHost.shellScript(Self.script)).standardOutput
            }
        }
        return try Self.parse(output, host: host, checkedAt: now())
    }

    static func parse(_ output: String, host: String?, checkedAt: Date) throws -> HostCapabilities {
        let fields = RemoteHost.records(output)
        guard !fields.isEmpty, fields.count.isMultiple(of: 3) else { throw HostCapabilityProbeError.unexpectedOutput }
        var available = Set<HostCapability>()
        var details: [HostCapability: String] = [:]
        for index in stride(from: 0, to: fields.count, by: 3) {
            guard let capability = HostCapability(rawValue: fields[index]) else { continue }
            if fields[index + 1] == "found" { available.insert(capability) }
            let detail = fields[index + 2].trimmingCharacters(in: .whitespacesAndNewlines)
            if !detail.isEmpty { details[capability] = detail }
        }
        guard !details.isEmpty || !available.isEmpty else { throw HostCapabilityProbeError.unexpectedOutput }
        return HostCapabilities(host: host, available: available, details: details, checkedAt: checkedAt)
    }

    static func withTimeout<T: Sendable>(_ limit: Duration, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let gate = TimeoutGate<T>()
        return try await withCheckedThrowingContinuation { continuation in
            gate.arm(continuation)
            Task {
                do { gate.finish(.success(try await work())) } catch { gate.finish(.failure(error)) }
            }
            Task {
                try? await Task.sleep(for: limit)
                gate.finish(.failure(HostCapabilityProbeError.timedOut(seconds: Int(limit.components.seconds))))
            }
        }
    }

    static let script = #"""
    limit() {
      s="${SATURN_PROBE_LIMIT:-$1}"; shift
      if command -v timeout >/dev/null 2>&1; then timeout "$s" "$@"; return; fi
      "$@" & p=$!
      ( sleep "$s" & sp=$!; trap 'kill $sp 2>/dev/null; exit 0' TERM; wait $sp; kill -TERM "$p" 2>/dev/null ) >/dev/null 2>&1 </dev/null &
      w=$!
      wait "$p"; r=$?
      kill -TERM "$w" 2>/dev/null; wait "$w" 2>/dev/null
      return $r
    }
    found() { printf 'found\0%s\0' "$1"; }
    missing() { printf 'missing\0%s\0' "$1"; }

    display_mac() {
      if command -v launchctl >/dev/null 2>&1; then
        session=$(launchctl managername 2>/dev/null)
        if [ -n "$session" ] && [ "$session" != Aqua ]; then
          missing "No GUI session ($session): nobody is logged in to this Mac’s desktop for this user, so screenshots can’t be taken."; return
        fi
      fi
      if ! command -v screencapture >/dev/null 2>&1; then missing "screencapture isn’t available."; return; fi
      f=$(mktemp "${TMPDIR:-/tmp}/saturn-probe.XXXXXX") || { missing "Couldn’t create a temporary file for a trial screenshot."; return; }
      if limit 10 screencapture -x -t png "$f" </dev/null >/dev/null 2>&1 && [ -s "$f" ]; then
        found "screencapture works in this GUI session."
      else
        missing "A trial screenshot failed: grant Screen Recording permission to the app running Saturn in System Settings → Privacy & Security → Screen Recording, or log in to the desktop."
      fi
      rm -f "$f"
    }

    display_other() {
      if [ -n "$DISPLAY" ]; then found "DISPLAY is $DISPLAY"
      elif [ -n "$WAYLAND_DISPLAY" ]; then found "WAYLAND_DISPLAY is $WAYLAND_DISPLAY"
      elif p=$(command -v xvfb-run 2>/dev/null); then found "No display, but xvfb-run can start a virtual one: $p"
      elif p=$(command -v Xvfb 2>/dev/null); then found "No display, but Xvfb can start a virtual one: $p"
      else missing "DISPLAY and WAYLAND_DISPLAY aren’t set, and Xvfb isn’t installed."
      fi
    }

    check_display() {
      case $(uname -s 2>/dev/null) in
        Darwin) display_mac ;;
        *) display_other ;;
      esac
    }

    check_headless_browser() {
      for b in chromium chromium-browser google-chrome google-chrome-stable chrome; do
        if p=$(command -v "$b" 2>/dev/null); then found "$p"; return; fi
      done
      if [ "$(uname -s 2>/dev/null)" = Darwin ]; then
        for p in "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome" "/Applications/Chromium.app/Contents/MacOS/Chromium"; do
          if [ -x "$p" ]; then found "$p"; return; fi
        done
      fi
      for c in "$PLAYWRIGHT_BROWSERS_PATH" "$HOME/.cache/ms-playwright" "$HOME/Library/Caches/ms-playwright"; do
        [ -n "$c" ] || continue
        for d in "$c"/chromium*; do
          if [ -d "$d" ]; then found "Playwright browser in $d"; return; fi
        done
      done
      missing "No chromium, google-chrome or chrome on PATH, and no Playwright browser cache."
    }

    check_xcodebuild() {
      if ! command -v xcodebuild >/dev/null 2>&1; then missing "xcodebuild isn’t installed."; return; fi
      v=$(limit 15 xcodebuild -version 2>&1 </dev/null); r=$?
      if [ $r -eq 0 ]; then found "$(printf '%s' "$v" | head -n 1)"
      else missing "xcodebuild -version failed: $(printf '%s' "$v" | head -n 1)"
      fi
    }

    check_docker() {
      if ! command -v docker >/dev/null 2>&1; then missing "docker isn’t installed."; return; fi
      if limit 10 docker info </dev/null >/dev/null 2>&1; then found "$(command -v docker)"
      else missing "docker is installed, but its daemon didn’t answer within 10 seconds."
      fi
    }

    check_network_egress() {
      if ! command -v curl >/dev/null 2>&1; then missing "curl isn’t installed, so network access can’t be checked."; return; fi
      if limit 8 curl -sSI --max-time 5 -o /dev/null https://github.com </dev/null >/dev/null 2>&1; then found "Reached https://github.com"
      else missing "Couldn’t reach https://github.com within 5 seconds."
      fi
    }

    check_sudo() {
      if ! command -v sudo >/dev/null 2>&1; then missing "sudo isn’t installed."; return; fi
      if limit 5 sudo -n true </dev/null >/dev/null 2>&1; then found "sudo works without a password."
      else missing "sudo needs a password."
      fi
    }

    dir=$(mktemp -d "${TMPDIR:-/tmp}/saturn-capabilities.XXXXXX") || exit 1
    for c in display headless_browser xcodebuild docker network_egress sudo; do
      check_$c > "$dir/$c" 2>/dev/null &
    done
    wait
    for c in display headless_browser xcodebuild docker network_egress sudo; do
      printf '%s\0' "$c"
      cat "$dir/$c"
    done
    rm -rf "$dir"
    """#
}

private final class TimeoutGate<T: Sendable>: Sendable {
    private let continuation = Mutex<CheckedContinuation<T, Error>?>(nil)

    func arm(_ continuation: CheckedContinuation<T, Error>) {
        self.continuation.withLock { $0 = continuation }
    }

    func finish(_ result: Result<T, Error>) {
        let pending = continuation.withLock { current in
            defer { current = nil }
            return current
        }
        pending?.resume(with: result)
    }
}

@MainActor
public final class HostCapabilityMonitor {
    public static let reuseInterval: TimeInterval = 60
    nonisolated static let probeOverride = Mutex<(@Sendable (Project) async throws -> HostCapabilities)?>(nil)

    let database: AppDatabase
    public var probe: @MainActor (Project) async throws -> HostCapabilities
    public var clock: @MainActor () -> Date = { .now }
    private var checks: [String: Task<HostCapabilities, Error>] = [:]

    public init(database: AppDatabase, probe: @escaping @MainActor (Project) async throws -> HostCapabilities) {
        self.database = database
        self.probe = probe
    }

    public func latest(for project: Project) -> HostCapabilities? {
        (try? database.hostCapabilities(host: project.host)) ?? nil
    }

    @discardableResult
    public func recheck(_ project: Project) async throws -> HostCapabilities {
        let key = project.host ?? ""
        if let running = checks[key] { return try await running.value }
        let check = Task { [probe] in
            var capabilities = try await probe(project)
            capabilities.host = project.host
            return capabilities
        }
        checks[key] = check
        defer { checks[key] = nil }
        let capabilities = try await check.value
        try database.saveHostCapabilities(capabilities)
        return capabilities
    }

    public func current(for project: Project) async throws -> HostCapabilities {
        if let latest = latest(for: project), latest.isFresh(at: clock(), within: Self.reuseInterval) { return latest }
        return try await recheck(project)
    }

    public func expectations(for project: Project, testing: TestingExpectations?) async -> (expectations: EffectiveExpectations?, problem: String?) {
        do {
            let capabilities = try await current(for: project)
            return (testing.map { EffectiveExpectations.resolve(testing: $0, capabilities: capabilities) }, nil)
        } catch {
            let reason = error.localizedDescription
            if let stored = latest(for: project) {
                let note = "The host capability check failed (\(reason)), so this run uses the result from \(stored.checkedAt.formatted(date: .abbreviated, time: .shortened))."
                guard let testing else { return (nil, note) }
                var resolved = EffectiveExpectations.resolve(testing: testing, capabilities: stored)
                resolved.note = note
                return (resolved, note)
            }
            let note = "The host capability check failed (\(reason)) and there’s no earlier result, so this run uses testing.yaml as written."
            return (testing.map { EffectiveExpectations.unadapted($0, note: note) }, note)
        }
    }
}
