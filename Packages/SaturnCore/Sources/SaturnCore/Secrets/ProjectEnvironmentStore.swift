import Foundation
import Synchronization

public protocol ProjectEnvironmentStore: Sendable {
    func variables(projectId: Int64) throws -> [String: String]
    func set(_ value: String, name: String, projectId: Int64) throws
    func remove(name: String, projectId: Int64) throws
    func names(projectId: Int64) throws -> [String]
}

extension ProjectEnvironmentStore {
    public func names(projectId: Int64) throws -> [String] {
        try variables(projectId: projectId).keys.sorted()
    }

    public func redactor(projectId: Int64) -> OutputRedactor {
        OutputRedactor(values: (try? variables(projectId: projectId)) ?? [:])
    }
}

public enum ProjectEnvironmentError: Error, LocalizedError, Equatable {
    case invalidName(String)
    case unreadableItem(projectId: Int64)

    public var errorDescription: String? {
        switch self {
        case .invalidName(let name):
            "“\(name)” is not a valid variable name. Use capital letters, digits and underscores, starting with a letter or underscore."
        case .unreadableItem(let projectId):
            "The environment for project \(projectId) in the Keychain is not a JSON object of names to values."
        }
    }
}

public enum ProjectEnvironmentName {
    public static func isValid(_ name: String) -> Bool {
        guard let first = name.unicodeScalars.first, isLeading(first) else { return false }
        return name.unicodeScalars.allSatisfy { isLeading($0) || ("0"..."9").contains($0) }
    }

    public static func validate(_ name: String) throws {
        guard isValid(name) else { throw ProjectEnvironmentError.invalidName(name) }
    }

    private static func isLeading(_ scalar: Unicode.Scalar) -> Bool {
        ("A"..."Z").contains(scalar) || scalar == "_"
    }
}

public final class InMemoryProjectEnvironmentStore: ProjectEnvironmentStore {
    private let storage: Mutex<[Int64: [String: String]]>

    public init(_ variables: [Int64: [String: String]] = [:]) {
        storage = Mutex(variables)
    }

    public func variables(projectId: Int64) throws -> [String: String] {
        storage.withLock { $0[projectId] ?? [:] }
    }

    public func set(_ value: String, name: String, projectId: Int64) throws {
        try ProjectEnvironmentName.validate(name)
        storage.withLock { $0[projectId, default: [:]][name] = value }
    }

    public func remove(name: String, projectId: Int64) throws {
        try ProjectEnvironmentName.validate(name)
        _ = storage.withLock { $0[projectId]?.removeValue(forKey: name) }
    }
}
