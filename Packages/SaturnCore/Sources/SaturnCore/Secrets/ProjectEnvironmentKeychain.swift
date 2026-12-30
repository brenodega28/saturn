import Foundation
import Security

public struct KeychainProjectEnvironmentStore: ProjectEnvironmentStore {
    public static let defaultService = "dev.saturn.project-env"

    public let service: String
    public let trustedApplicationPaths: [String]

    public init(service: String = Self.defaultService, trustedApplicationPaths: [String] = ProjectEnvironmentTrustedApps.current.paths) {
        self.service = service
        self.trustedApplicationPaths = trustedApplicationPaths
    }

    public func variables(projectId: Int64) throws -> [String: String] {
        guard let data = try readItem(projectId: projectId) else { return [:] }
        guard let variables = try? JSONDecoder().decode([String: String].self, from: data) else {
            throw ProjectEnvironmentError.unreadableItem(projectId: projectId)
        }
        return variables
    }

    public func set(_ value: String, name: String, projectId: Int64) throws {
        try ProjectEnvironmentName.validate(name)
        var variables = try variables(projectId: projectId)
        variables[name] = value
        try write(variables, projectId: projectId)
    }

    public func remove(name: String, projectId: Int64) throws {
        try ProjectEnvironmentName.validate(name)
        var variables = try variables(projectId: projectId)
        guard variables.removeValue(forKey: name) != nil else { return }
        if variables.isEmpty {
            try deleteItem(projectId: projectId)
        } else {
            try write(variables, projectId: projectId)
        }
    }

    public func deleteItem(projectId: Int64) throws {
        let status = SecItemDelete(baseQuery(projectId: projectId) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }

    private func readItem(projectId: Int64) throws -> Data? {
        var query = baseQuery(projectId: projectId)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        switch status {
        case errSecSuccess: return item as? Data
        case errSecItemNotFound: return nil
        default: throw KeychainError(status: status)
        }
    }

    private func write(_ variables: [String: String], projectId: Int64) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(variables)
        let updateStatus = SecItemUpdate(baseQuery(projectId: projectId) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw KeychainError(status: updateStatus) }

        var item = baseQuery(projectId: projectId)
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = label(projectId: projectId)
        if let access = trustedAccess(projectId: projectId) {
            item[kSecAttrAccess as String] = access
        }
        let addStatus = SecItemAdd(item as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
    }

    private func trustedAccess(projectId: Int64) -> SecAccess? {
        let factory: any KeychainAccessFactory = TrustedApplicationAccessFactory()
        return factory.access(label: label(projectId: projectId), trustedApplicationPaths: trustedApplicationPaths)
    }

    private func label(projectId: Int64) -> String {
        "Saturn project \(projectId) environment"
    }

    private func baseQuery(projectId: Int64) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: String(projectId),
        ]
    }
}

public struct ProjectEnvironmentTrustedApps: Sendable, Equatable {
    public var appPath: String?
    public var daemonPath: String?
    public var currentPath: String?

    public init(appPath: String?, daemonPath: String?, currentPath: String? = nil) {
        self.appPath = appPath
        self.daemonPath = daemonPath
        self.currentPath = currentPath
    }

    public static var current: ProjectEnvironmentTrustedApps {
        resolve(executable: Bundle.main.executableURL)
    }

    public static func resolve(executable: URL?) -> ProjectEnvironmentTrustedApps {
        guard let executable = executable?.resolvingSymlinksInPath() else { return ProjectEnvironmentTrustedApps(appPath: nil, daemonPath: nil) }
        let components = executable.pathComponents
        guard let appIndex = components.lastIndex(where: { $0.hasSuffix(".app") }) else {
            return ProjectEnvironmentTrustedApps(appPath: nil, daemonPath: executable.path, currentPath: executable.path)
        }
        let app = NSString.path(withComponents: Array(components[...appIndex]))
        let daemon = URL(fileURLWithPath: app).appending(path: "Contents/Helpers/saturnd").path
        return ProjectEnvironmentTrustedApps(appPath: app, daemonPath: daemon, currentPath: executable.path)
    }

    public var paths: [String] {
        var seen = Set<String>()
        return [appPath, daemonPath, currentPath].compactMap { $0 }.filter { seen.insert($0).inserted }
    }
}

protocol KeychainAccessFactory {
    func access(label: String, trustedApplicationPaths: [String]) -> SecAccess?
}

struct TrustedApplicationAccessFactory: KeychainAccessFactory {
    @available(macOS, deprecated: 10.10)
    func access(label: String, trustedApplicationPaths: [String]) -> SecAccess? {
        let applications: [SecTrustedApplication] = trustedApplicationPaths.compactMap { path in
            guard FileManager.default.fileExists(atPath: path) else { return nil }
            var application: SecTrustedApplication?
            return SecTrustedApplicationCreateFromPath(path, &application) == errSecSuccess ? application : nil
        }
        guard !applications.isEmpty else { return nil }
        var access: SecAccess?
        guard SecAccessCreate(label as CFString, applications as CFArray, &access) == errSecSuccess else { return nil }
        return access
    }
}
