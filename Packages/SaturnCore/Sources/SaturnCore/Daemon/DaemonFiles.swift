import Foundation

public struct DaemonSettings: Codable, Sendable, Hashable {
    public var providerMode: ProviderMode?
    public var remoteAccess: RemoteAccessSettings?
    public var autoFailover: Bool?
    public var planLimitThreshold: Double?
    public var claudeModelVersions: [String: String]?

    public init(
        providerMode: ProviderMode? = nil, remoteAccess: RemoteAccessSettings? = nil, autoFailover: Bool? = nil, planLimitThreshold: Double? = nil,
        claudeModelVersions: [String: String]? = nil
    ) {
        self.providerMode = providerMode
        self.remoteAccess = remoteAccess
        self.autoFailover = autoFailover
        self.planLimitThreshold = planLimitThreshold
        self.claudeModelVersions = claudeModelVersions
    }

    public var isAutoFailoverEnabled: Bool { autoFailover ?? true }
    public var effectivePlanLimitThreshold: Double {
        PlanLimitGuard.clampThreshold(planLimitThreshold ?? PlanLimitGuard.defaultThreshold)
    }
}

enum DaemonFiles {
    static func loadIdentity(paths: AppPaths) throws -> DaemonIdentity {
        if let data = try? Data(contentsOf: paths.daemonIdentity),
           var identity = try? JSONDecoder().decode(DaemonIdentity.self, from: data) {
            if identity.protocolVersion != SaturnProtocol.version {
                identity.protocolVersion = SaturnProtocol.version
                try write(identity, to: paths.daemonIdentity)
            }
            return identity
        }
        let identity = DaemonIdentity(id: UUID(), name: Host.current().localizedName ?? ProcessInfo.processInfo.hostName)
        try write(identity, to: paths.daemonIdentity)
        return identity
    }

    static func loadSettings(paths: AppPaths) -> DaemonSettings? {
        guard let data = try? Data(contentsOf: paths.daemonSettings) else { return nil }
        return try? JSONDecoder().decode(DaemonSettings.self, from: data)
    }

    static func saveSettings(_ settings: DaemonSettings, paths: AppPaths) throws {
        try write(settings, to: paths.daemonSettings)
    }

    static func write(_ value: some Encodable, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }
}
