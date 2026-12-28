import Foundation

public enum EvalExport {
    static let versionPattern = "^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$"

    public static func docsFolder(in repository: URL) -> URL {
        repository.appending(path: "docs/evals", directoryHint: .isDirectory)
    }

    public static func write(_ run: EvalSuiteRun, previous: EvalSuiteRun?, repository: URL, version: String) throws -> EvalExportResult {
        let version = version.trimmingCharacters(in: .whitespacesAndNewlines)
        guard version.range(of: versionPattern, options: .regularExpression) != nil, version != ".", version != ".." else {
            throw EvalSuiteError.invalidField(file: "eval.suite.export", field: "version", reason: "use letters, digits, dots, dashes or underscores, like v1.4.0")
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: repository.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw EvalSuiteError.invalidField(file: "eval.suite.export", field: "repoPath", reason: "\(repository.path) isn’t a folder")
        }
        let docs = docsFolder(in: repository)
        let folder = docs.appending(path: version, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let index = folder.appending(path: "index.html")
        let results = folder.appending(path: "results.json")
        try Data(EvalReportRenderer.suiteHTML(run, previous: previous).utf8).write(to: index, options: .atomic)
        try resultsEncoder.encode(run).write(to: results, options: .atomic)
        let versionsIndex = try writeVersionsIndex(docs)
        return EvalExportResult(indexPath: index.path, resultsPath: results.path, versionsIndexPath: versionsIndex.path)
    }

    @discardableResult
    public static func writeVersionsIndex(_ docs: URL) throws -> URL {
        let index = docs.appending(path: "index.html")
        try Data(EvalReportRenderer.versionsIndexHTML(versions(in: docs)).utf8).write(to: index, options: .atomic)
        return index
    }

    public static func versions(in docs: URL) -> [EvalVersionEntry] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: docs, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return folders.compactMap { folder in
            guard let data = try? Data(contentsOf: folder.appending(path: "results.json")),
                  let run = try? EvalRunStore.decoder.decode(EvalSuiteRun.self, from: data) else { return nil }
            return EvalVersionEntry(version: folder.lastPathComponent, run: run)
        }
    }

    static let resultsEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }()
}
