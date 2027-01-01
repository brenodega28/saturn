import Foundation

public protocol SaturnConfigFile: Codable, Sendable {
    static var fileName: String { get }
}

extension SaturnConfigFile {
    public static var relativePath: String { "\(ProjectConfig.directoryName)/\(fileName)" }

    public static func file(in repository: URL) -> URL {
        ProjectConfig.directory(in: repository).appending(path: fileName)
    }
}
