import Darwin
import Foundation
import IOKit
import SystemConfiguration

public final class SystemMachineProbe: MachineProbe {
    private let environment: [String: String]
    private let cachedFacts = FactsCache()

    public init(environment: [String: String] = ToolLocator().environment()) {
        self.environment = environment
    }

    private var locator: ToolLocator { ToolLocator(environment: environment) }

    public func facts() async -> MachineFacts {
        if let facts = await cachedFacts.value { return facts }
        let hardware = Self.nativeHardware()
        let ports = Self.systemInterfaceNames()
        let machine = hardware.machine
        let memory = Int64(ProcessInfo.processInfo.physicalMemory)
        let model = [machine, hardware.chip, MachineFormat.memory(memory)].compactMap { $0 }.joined(separator: " · ")
        let facts = MachineFacts(
            kind: machine.contains("MacBook") ? .laptop : .desktop, model: model, memoryBytes: memory,
            os: Self.osVersion(), bootedAt: Self.bootTime(), interfaceNames: ports
        )
        await cachedFacts.store(facts)
        return facts
    }

    public func toolVersion(_ name: String) async -> String? {
        guard let command = MachineTools.commands[name], let url = locator.locate(command.tool),
              let result = await run(url, command.arguments, timeout: 10), result.succeeded else { return nil }
        return MachineTools.version(in: result.standardOutput + result.standardError)
    }

    public func docker() async -> DockerStatus {
        let app = FileManager.default.fileExists(atPath: "/Applications/Docker.app")
        guard let docker = locator.locate("docker") else { return app ? .notRunning(version: nil) : .missing }
        if let info = await run(docker, ["info", "--format", "{{.ServerVersion}}"], timeout: 8), info.succeeded,
           let version = MachineTools.version(in: info.standardOutput) {
            return .running(version: version)
        }
        let client = await run(docker, ["--version"], timeout: 5).flatMap { MachineTools.version(in: $0.standardOutput) }
        return .notRunning(version: client)
    }

    public func processes(_ pids: [Int32]) async -> [Int32: ProcessStats] {
        let arguments = ["-o", "pid=,pcpu=,rss=,etime=", "-p", pids.map(String.init).joined(separator: ",")]
        guard !pids.isEmpty, let result = await run(URL(fileURLWithPath: "/bin/ps"), arguments, timeout: 5) else { return [:] }
        return ProcessTable.stats(fromPS: result.standardOutput)
    }

    public func topMemoryApps(limit: Int) async -> [MachineApp] {
        guard let text = await output("/bin/ps", ["-axo", "rss=,comm="], timeout: 5) else { return [] }
        return ProcessTable.topApps(fromPS: text, limit: limit)
    }

    public func diskUsage(of url: URL) async -> Int64? {
        guard let result = await run(URL(fileURLWithPath: "/usr/bin/du"), ["-sk", url.path], timeout: 30),
              let line = result.standardOutput.split(separator: "\n").last(where: { !$0.hasPrefix("du:") }),
              let kilobytes = line.split(whereSeparator: \.isWhitespace).first.flatMap({ Int64($0) }) else { return nil }
        return kilobytes * 1024
    }

    public func gitIdentity() async -> String? {
        guard let git = locator.locate("git") else { return nil }
        let name = await run(git, ["config", "--global", "user.name"], timeout: 5)?.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        let email = await run(git, ["config", "--global", "user.email"], timeout: 5)?.standardOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let name, !name.isEmpty, let email, !email.isEmpty else { return nil }
        return "\(name) <\(email)>"
    }

    public func isWritable(_ url: URL) async -> Bool {
        FileManager.default.isWritableFile(atPath: url.path)
    }

    public func busyPorts(in range: ClosedRange<Int>) async -> [Int] {
        await withTaskGroup(of: Int?.self) { group in
            for port in range {
                group.addTask { await PortProbe.isListening(port: port) ? port : nil }
            }
            var busy: [Int] = []
            for await port in group { if let port { busy.append(port) } }
            return busy.sorted()
        }
    }

    public func clockOffset() async -> Double? {
        guard let text = await output("/usr/bin/sntp", ["-t", "3", "time.apple.com"], timeout: 8) else { return nil }
        return Self.sntpOffset(text)
    }

    public func openDocker() async throws {
        _ = try await CommandRunner(environment: environment).runChecked(URL(fileURLWithPath: "/usr/bin/open"), ["-a", "Docker"])
    }

    private func output(_ path: String, _ arguments: [String], timeout: TimeInterval) async -> String? {
        guard let result = await run(URL(fileURLWithPath: path), arguments, timeout: timeout), result.succeeded else { return nil }
        return result.standardOutput
    }

    private func run(_ executable: URL, _ arguments: [String], timeout: TimeInterval) async -> CommandResult? {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return nil }
        return try? await TimedCommand.run(executable, arguments, environment: environment, timeout: .seconds(timeout))
    }

    static func nativeHardware() -> (machine: String, chip: String?) {
        let machine = productName()
            ?? sysctlString("hw.model").flatMap(Self.machineName(fromModelIdentifier:))
            ?? "Mac"
        let chip = sysctlString("machdep.cpu.brand_string")?
            .replacingOccurrences(of: "Apple ", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (machine, chip?.isEmpty == false ? chip : nil)
    }

    static func productName() -> String? {
        let entry = IORegistryEntryFromPath(kIOMainPortDefault, "IODeviceTree:/product")
        guard entry != 0 else { return nil }
        defer { IOObjectRelease(entry) }
        guard let data = IORegistryEntryCreateCFProperty(entry, "product-name" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? Data else {
            return nil
        }
        let raw = String(decoding: data.prefix(while: { $0 != 0 }), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        if let paren = raw.range(of: " (") {
            let base = String(raw[..<paren.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            return base.isEmpty ? raw : base
        }
        return raw
    }

    static func sysctlString(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buffer, &size, nil, 0) == 0 else { return nil }
        let bytes = buffer.prefix(while: { $0 != 0 }).map { UInt8(bitPattern: $0) }
        let value = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    static func machineName(fromModelIdentifier identifier: String) -> String? {
        let prefixes: [(String, String)] = [
            ("MacBookPro", "MacBook Pro"),
            ("MacBookAir", "MacBook Air"),
            ("MacBook", "MacBook"),
            ("Macmini", "Mac mini"),
            ("MacPro", "Mac Pro"),
            ("iMacPro", "iMac Pro"),
            ("iMac", "iMac"),
        ]
        for (prefix, name) in prefixes where identifier.hasPrefix(prefix) {
            return name
        }
        return identifier.isEmpty ? nil : identifier
    }

    static func systemInterfaceNames() -> [String: String] {
        guard let interfaces = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [:] }
        var names: [String: String] = [:]
        for interface in interfaces {
            guard let bsd = SCNetworkInterfaceGetBSDName(interface) as String?,
                  let display = SCNetworkInterfaceGetLocalizedDisplayName(interface) as String?,
                  !bsd.isEmpty, !display.isEmpty else { continue }
            names[bsd] = display
        }
        return names
    }

    static func hardware(_ json: String) -> (machine: String, chip: String?)? {
        guard let data = json.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entry = (root["SPHardwareDataType"] as? [[String: Any]])?.first,
              let machine = entry["machine_name"] as? String else { return nil }
        let chip = (entry["chip_type"] as? String ?? entry["cpu_type"] as? String)?.replacingOccurrences(of: "Apple ", with: "")
        return (machine, chip)
    }

    static func interfaceNames(_ text: String) -> [String: String] {
        var names: [String: String] = [:]
        var port: String?
        for line in text.split(separator: "\n") {
            if line.hasPrefix("Hardware Port: ") {
                port = String(line.dropFirst("Hardware Port: ".count))
            } else if line.hasPrefix("Device: "), let current = port {
                names[String(line.dropFirst("Device: ".count))] = current
            }
        }
        return names
    }

    static func sntpOffset(_ text: String) -> Double? {
        text.firstMatch(of: /([+-]\d+\.\d+)\s+\+\/-/).flatMap { Double($0.1) }
    }

    static func osVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let patch = version.patchVersion > 0 ? ".\(version.patchVersion)" : ""
        return "macOS \(version.majorVersion).\(version.minorVersion)\(patch)"
    }

    static func bootTime() -> Date? {
        var boot = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &boot, &size, nil, 0) == 0, boot.tv_sec > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(boot.tv_sec))
    }
}

private actor FactsCache {
    var value: MachineFacts?
    func store(_ facts: MachineFacts) { value = facts }
}

public enum ProcessTable {
    public static func stats(fromPS text: String) -> [Int32: ProcessStats] {
        var stats: [Int32: ProcessStats] = [:]
        for line in text.split(separator: "\n") {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard fields.count >= 4, let pid = Int32(fields[0]), let cpu = Double(fields[1]), let rss = Int64(fields[2]) else { continue }
            stats[pid] = ProcessStats(cpuPercent: cpu, memoryBytes: rss * 1024, elapsed: elapsedSeconds(String(fields[3])) ?? 0)
        }
        return stats
    }

    public static func elapsedSeconds(_ text: String) -> TimeInterval? {
        let dayParts = text.split(separator: "-")
        let days = dayParts.count == 2 ? Double(dayParts[0]) ?? 0 : 0
        let clock = (dayParts.last ?? "").split(separator: ":").compactMap { Double($0) }
        guard (2...3).contains(clock.count) else { return nil }
        let seconds = clock.reduce(0.0) { $0 * 60 + $1 }
        return days * 86400 + seconds
    }

    public static func topApps(fromPS text: String, limit: Int) -> [MachineApp] {
        var totals: [String: Int64] = [:]
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let space = trimmed.firstIndex(of: " "), let rss = Int64(trimmed[..<space]) else { continue }
            let command = trimmed[space...].trimmingCharacters(in: .whitespaces)
            totals[appName(command), default: 0] += rss * 1024
        }
        return totals.map { MachineApp(name: $0.key, bytes: $0.value) }
            .sorted { $0.bytes != $1.bytes ? $0.bytes > $1.bytes : $0.name < $1.name }
            .prefix(limit).map { $0 }
    }

    public static func appName(_ command: String) -> String {
        if let bundle = command.split(separator: "/").first(where: { $0.hasSuffix(".app") }) {
            return String(bundle.dropLast(4))
        }
        return (command as NSString).lastPathComponent
    }
}

public enum MachineFormat {
    public static func bytes(_ bytes: Int64) -> String {
        let value = Double(bytes)
        if value >= 1e12 { return String(format: "%.1f TB", value / 1e12).replacingOccurrences(of: ".0 ", with: " ") }
        if value >= 1e9 {
            let gigabytes = value / 1e9
            return gigabytes >= 100 ? "\(Int(gigabytes.rounded())) GB" : String(format: "%.1f GB", gigabytes)
        }
        if value >= 1e6 { return value < 1e7 ? String(format: "%.1f MB", value / 1e6) : "\(Int((value / 1e6).rounded())) MB" }
        if value >= 1e3 { return "\(Int((value / 1e3).rounded())) KB" }
        return "\(bytes) B"
    }

    public static func memory(_ bytes: Int64) -> String {
        "\(Int((Double(bytes) / 1_073_741_824).rounded())) GB"
    }

    public static func rate(_ bytesPerSecond: Double) -> String {
        bytes(Int64(bytesPerSecond.rounded())) + "/s"
    }

    public static func duration(_ seconds: TimeInterval) -> String {
        let minutes = Int(max(0, seconds) / 60)
        if minutes < 1 { return "<1 min" }
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours) h" }
        let days = hours / 24
        return days == 1 ? "1 day" : "\(days) days"
    }
}
