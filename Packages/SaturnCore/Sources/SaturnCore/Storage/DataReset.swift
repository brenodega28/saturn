import Foundation

public enum DataResetError: Error, LocalizedError, Equatable {
    case dangerousRoot(String)
    case couldNotRemove([String])

    public var errorDescription: String? {
        switch self {
        case .dangerousRoot(let path):
            "Saturn won’t clear \(path): it isn’t a Saturn data folder."
        case .couldNotRemove(let paths):
            "Saturn couldn’t delete \(paths.joined(separator: ", "))."
        }
    }
}

public enum DataReset {
    public static func perform(paths: AppPaths, secrets: any SecretStore, keeping: Set<URL> = []) throws {
        try perform(paths: paths, secrets: secrets, keeping: keeping, home: URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true))
    }

    static func perform(paths: AppPaths, secrets: any SecretStore, keeping: Set<URL>, home: URL) throws {
        let root = paths.root.standardizedFileURL
        try refuseDangerous(root, home: home)
        let kept = Set(keeping.map { $0.standardizedFileURL.path })
        var failures: [String] = []
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? [] {
            let entry = root.appending(path: name).standardizedFileURL
            guard !kept.contains(entry.path) else { continue }
            do {
                try FileManager.default.removeItem(atPath: entry.path)
            } catch {
                failures.append(entry.path)
            }
        }
        for key in SecretKey.allCases {
            try secrets.delete(key)
        }
        if !failures.isEmpty { throw DataResetError.couldNotRemove(failures) }
    }

    static func refuseDangerous(_ root: URL, home: URL = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)) throws {
        let candidates = [root, root.resolvingSymlinksInPath()].map(\.standardizedFileURL.path)
        let forbidden = ["/", home.standardizedFileURL.path, home.resolvingSymlinksInPath().standardizedFileURL.path]
        let tooShallow = [root, root.resolvingSymlinksInPath()].contains { $0.standardizedFileURL.pathComponents.count < 3 }
        if tooShallow || candidates.contains(where: forbidden.contains) {
            throw DataResetError.dangerousRoot(root.path)
        }
    }
}
