import Foundation

public struct OrbitCheck: Sendable, Equatable, Codable {
    public enum Kind: String, Sendable, Equatable, Codable, CaseIterable {
        case staleSocket, hung, outdatedBuild, launchAgent, lockedDatabase, crashLoop

        public var title: String {
            switch self {
            case .staleSocket: "Leftover socket"
            case .hung: "Responding"
            case .outdatedBuild: "Up to date"
            case .launchAgent: "Login item"
            case .lockedDatabase: "Database access"
            case .crashLoop: "Stays running"
            }
        }
    }

    public enum Status: String, Sendable, Equatable, Codable {
        case ok, fixed, needsUser, failed

        public var label: String {
            switch self {
            case .ok: "OK"
            case .fixed: "Fixed"
            case .needsUser: "Needs you"
            case .failed: "Failed"
            }
        }
    }

    public var kind: Kind
    public var status: Status
    public var detail: String

    public init(kind: Kind, status: Status, detail: String) {
        self.kind = kind
        self.status = status
        self.detail = detail
    }
}

public enum LaunchAgentState: String, Sendable, Equatable, Codable {
    case enabled, notRegistered, notFound, requiresApproval
}

public struct OrbitFindings: Sendable, Equatable, Codable {
    public var daemonPID: Int32?
    public var hungPID: Int32?
    public var lockingPIDs: [Int32] = []
    public var startingPIDs: [Int32] = []
    public var needsStart = false
    public var outdatedBusyCount = 0
    public var startError: String?

    public init(daemonPID: Int32? = nil, hungPID: Int32? = nil, lockingPIDs: [Int32] = [], startingPIDs: [Int32] = [], needsStart: Bool = false, outdatedBusyCount: Int = 0, startError: String? = nil) {
        self.daemonPID = daemonPID
        self.hungPID = hungPID
        self.lockingPIDs = lockingPIDs
        self.startingPIDs = startingPIDs
        self.needsStart = needsStart
        self.outdatedBusyCount = outdatedBusyCount
        self.startError = startError
    }
}

public struct OrbitReport: Sendable, Equatable, Codable {
    public var checks: [OrbitCheck]
    public var findings: OrbitFindings

    public init(checks: [OrbitCheck], findings: OrbitFindings = OrbitFindings()) {
        self.checks = checks
        self.findings = findings
    }

    public static let empty = OrbitReport(checks: [])

    public func check(_ kind: OrbitCheck.Kind) -> OrbitCheck? {
        checks.first { $0.kind == kind }
    }

    public func status(of kind: OrbitCheck.Kind) -> OrbitCheck.Status? {
        check(kind)?.status
    }

    public var fixes: [OrbitCheck] { checks.filter { $0.status == .fixed } }
    public var needsUser: [OrbitCheck] { checks.filter { $0.status == .needsUser } }
    public var failures: [OrbitCheck] { checks.filter { $0.status == .failed } }
    public var isHealthy: Bool { checks.allSatisfy { $0.status == .ok || $0.status == .fixed } && findings.startError == nil }
    public var isCrashLooping: Bool { status(of: .crashLoop) == .needsUser }
    public var outdatedBusyCount: Int { findings.outdatedBusyCount }
    public var noteworthy: [OrbitCheck] { checks.filter { $0.status == .fixed || ($0.status == .needsUser && $0.kind != .outdatedBuild) } }

    public var details: String {
        var lines = checks.map { "[\($0.status.label)] \($0.kind.title): \($0.detail)" }
        if let startError = findings.startError { lines.append("Start: \(startError)") }
        return lines.joined(separator: "\n")
    }

    mutating func update(_ kind: OrbitCheck.Kind, _ status: OrbitCheck.Status, _ detail: String) {
        guard let index = checks.firstIndex(where: { $0.kind == kind }) else {
            checks.append(OrbitCheck(kind: kind, status: status, detail: detail))
            return
        }
        checks[index] = OrbitCheck(kind: kind, status: status, detail: detail)
    }
}
