import Foundation
import Yams

public enum EvalSuiteError: Error, LocalizedError, Sendable, Equatable {
    case invalidField(file: String, field: String, reason: String)
    case unreadable(file: String, reason: String)
    case duplicateCase(String)
    case unknownCase(String)
    case unknownRubric(caseID: String, rubric: String)
    case noEvalsFolder
    case unknownRun(String)

    public var errorDescription: String? {
        switch self {
        case .invalidField(let file, let field, let reason): "\(file): `\(field)` \(reason)"
        case .unreadable(let file, let reason): "\(file) can’t be read: \(reason)"
        case .duplicateCase(let id): "Two cases use the id \(id)."
        case .unknownCase(let id): "There is no eval case \(id)."
        case .unknownRubric(let caseID, let rubric): "Case \(caseID) names rubric \(rubric), which doesn’t exist."
        case .noEvalsFolder: "No project in this daemon has an evals/ folder. Pass repoPath."
        case .unknownRun(let id): "There is no eval run \(id)."
        }
    }
}

struct EvalFields {
    let file: String
    let values: [String: Any]
    var prefix = ""

    func fail(_ field: String, _ reason: String) -> EvalSuiteError {
        .invalidField(file: file, field: prefix + field, reason: reason)
    }

    func string(_ field: String) throws -> String {
        guard let value = try optionalString(field) else { throw fail(field, "is required") }
        return value
    }

    func optionalString(_ field: String) throws -> String? {
        guard let raw = values[field], !(raw is NSNull) else { return nil }
        let text: String
        switch raw {
        case let value as String: text = value
        case let value as Int: text = String(value)
        case let value as Double: text = String(value)
        default: throw fail(field, "must be text")
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw fail(field, "must not be empty") }
        return trimmed
    }

    func number(_ field: String) throws -> Double {
        guard let raw = values[field] else { throw fail(field, "is required") }
        switch raw {
        case let value as Int: return Double(value)
        case let value as Double: return value
        default: throw fail(field, "must be a number")
        }
    }

    func list(_ field: String, required: Bool = false) throws -> [Any] {
        guard let raw = values[field], !(raw is NSNull) else {
            if required { throw fail(field, "is required") }
            return []
        }
        guard let items = raw as? [Any] else { throw fail(field, "must be a list") }
        return items
    }

    func entries(_ field: String, required: Bool = false) throws -> [EvalFields] {
        try list(field, required: required).enumerated().map { index, item in
            guard let values = item as? [String: Any] else { throw fail("\(field)[\(index)]", "must be a mapping") }
            return EvalFields(file: file, values: values, prefix: "\(prefix)\(field)[\(index)].")
        }
    }
}

public enum EvalCaseLoader {
    public static let folderName = "evals"
    static let identifierPattern = "^[a-z0-9][a-z0-9-]*$"
    static let commitPattern = "^[0-9a-f]{7,40}$"

    public static func evalsFolder(in repository: URL) -> URL {
        repository.appending(path: folderName, directoryHint: .isDirectory)
    }

    public static func hasEvals(_ repository: URL) -> Bool {
        FileManager.default.fileExists(atPath: evalsFolder(in: repository).appending(path: "cases").path)
    }

    public static func load(repository: URL) throws -> EvalSuite {
        let root = evalsFolder(in: repository)
        guard hasEvals(repository) else { throw EvalSuiteError.noEvalsFolder }
        let rubrics = try loadRubrics(root.appending(path: "rubrics", directoryHint: .isDirectory))
        let labels = try loadLabels(root.appending(path: "rubrics/labels", directoryHint: .isDirectory), rubrics: rubrics)
        var cases: [EvalCase] = []
        for folder in try children(of: root.appending(path: "cases", directoryHint: .isDirectory)) where isDirectory(folder) {
            let file = folder.appending(path: "case.yaml")
            guard FileManager.default.fileExists(atPath: file.path) else { continue }
            let parsed = try parseCase(try read(file), file: relative(file, to: repository))
            guard parsed.id == folder.lastPathComponent else {
                throw EvalSuiteError.invalidField(file: relative(file, to: repository), field: "id", reason: "must match its folder name \(folder.lastPathComponent)")
            }
            if let rubric = parsed.rubric, rubrics[rubric] == nil { throw EvalSuiteError.unknownRubric(caseID: parsed.id, rubric: rubric) }
            try checkFiles(of: parsed, in: folder, file: relative(file, to: repository))
            guard !cases.contains(where: { $0.id == parsed.id }) else { throw EvalSuiteError.duplicateCase(parsed.id) }
            cases.append(parsed)
        }
        return EvalSuite(root: root, cases: cases.sorted { $0.id < $1.id }, rubrics: rubrics, labels: labels)
    }

    public static func parseCase(_ text: String, file: String) throws -> EvalCase {
        let fields = try mapping(text, file: file)
        let id = try fields.string("id")
        guard id.range(of: identifierPattern, options: .regularExpression) != nil else {
            throw fields.fail("id", "must use lowercase letters, digits and dashes")
        }
        guard let kind = EvalCaseKind(rawValue: try fields.string("kind")) else {
            throw fields.fail("kind", "must be one of \(EvalCaseKind.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        let commit = try fields.string("repoCommit").lowercased()
        guard commit.range(of: commitPattern, options: .regularExpression) != nil else {
            throw fields.fail("repoCommit", "must be a commit hash")
        }
        let answers = try fields.entries("answers").map { entry in
            let match = try entry.string("match")
            guard (try? NSRegularExpression(pattern: match)) != nil else { throw entry.fail("match", "is not a valid regular expression") }
            return EvalAnswer(match: match, answer: try entry.string("answer"))
        }
        let checks = try fields.list("checks").enumerated().map { index, item in
            guard let command = item as? String, !command.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw fields.fail("checks[\(index)]", "must be a shell command")
            }
            return command
        }
        let pins = try fields.values["expectedPins"] == nil ? nil : fields.entries("expectedPins").map { entry in
            let lines = try entry.list("lines").compactMap { $0 as? Int }
            guard lines.count == 2, lines[0] >= 1, lines[0] <= lines[1] else { throw entry.fail("lines", "must be [from, to] with 1 ≤ from ≤ to") }
            return EvalExpectedPin(file: try entry.string("file"), lines: lines)
        }
        let paths = try fields.values["expectedPaths"] == nil ? nil : fields.list("expectedPaths").enumerated().map { index, item in
            guard let path = item as? String, !path.trimmingCharacters(in: .whitespaces).isEmpty else {
                throw fields.fail("expectedPaths[\(index)]", "must be a path or a folder ending in /")
            }
            return path
        }
        let timeout = try fields.number("timeoutMinutes")
        guard timeout > 0 else { throw fields.fail("timeoutMinutes", "must be above 0") }
        let baseline = try fields.number("baselineCostUSD")
        guard baseline >= 0 else { throw fields.fail("baselineCostUSD", "must not be negative") }
        let parsed = EvalCase(
            id: id, kind: kind, title: try fields.string("title"), sourceTask: try fields.optionalString("sourceTask"),
            repoCommit: commit, request: try fields.string("request"), answers: answers,
            hiddenTests: try fields.optionalString("hiddenTests"), checks: checks, rubric: try fields.optionalString("rubric"),
            plantedPatch: try fields.optionalString("plantedPatch"), expectedPins: pins, expectedPaths: paths,
            timeoutMinutes: timeout, baselineCostUSD: baseline
        )
        try requireKindFields(parsed, fields: fields)
        return parsed
    }

    static func requireKindFields(_ parsed: EvalCase, fields: EvalFields) throws {
        switch parsed.kind {
        case .replay:
            guard parsed.hiddenTests != nil else { throw fields.fail("hiddenTests", "is required for a replay case") }
            guard !parsed.checks.isEmpty else { throw fields.fail("checks", "needs at least one command for a replay case") }
        case .rubric:
            guard parsed.rubric != nil else { throw fields.fail("rubric", "is required for a rubric case") }
        case .plantedBug:
            guard parsed.plantedPatch != nil else { throw fields.fail("plantedPatch", "is required for a planted-bug case") }
            guard let pins = parsed.expectedPins, !pins.isEmpty else { throw fields.fail("expectedPins", "needs at least one pin for a planted-bug case") }
        }
    }

    public static func parseRubric(_ text: String, file: String) throws -> EvalRubric {
        let fields = try mapping(text, file: file)
        guard let target = EvalRubricTarget(rawValue: try fields.string("target")) else {
            throw fields.fail("target", "must be one of \(EvalRubricTarget.allCases.map(\.rawValue).joined(separator: ", "))")
        }
        let criteria = try fields.entries("criteria", required: true).map { entry in
            guard let scale = EvalScale(rawValue: try entry.string("scale")) else { throw entry.fail("scale", "must be 0-2 or pass/fail") }
            return EvalCriterion(name: try entry.string("name"), scale: scale, guidance: try entry.string("guidance"))
        }
        guard !criteria.isEmpty else { throw fields.fail("criteria", "needs at least one criterion") }
        guard Set(criteria.map(\.name)).count == criteria.count else { throw fields.fail("criteria", "repeats a criterion name") }
        return EvalRubric(id: try fields.string("id"), target: target, criteria: criteria)
    }

    public static func parseLabel(_ text: String, file: String, rubrics: [String: EvalRubric]) throws -> EvalJudgeLabel {
        let fields = try mapping(text, file: file)
        let rubricID = try fields.string("rubric")
        guard let rubric = rubrics[rubricID] else { throw fields.fail("rubric", "names \(rubricID), which doesn’t exist") }
        let scores = try fields.entries("scores", required: true).map { entry in
            let name = try entry.string("name")
            guard let criterion = rubric.criteria.first(where: { $0.name == name }) else { throw entry.fail("name", "isn’t a criterion of \(rubricID)") }
            let score = try entry.number("score")
            guard score >= 0, score <= criterion.scale.maxScore, score == score.rounded() else { throw entry.fail("score", "must be \(criterion.scale.prompt)") }
            return EvalLabelScore(name: name, score: score)
        }
        return EvalJudgeLabel(id: try fields.string("id"), rubric: rubricID, sample: try fields.string("sample"), scores: scores)
    }

    static func loadRubrics(_ folder: URL) throws -> [String: EvalRubric] {
        var rubrics: [String: EvalRubric] = [:]
        for file in try children(of: folder) where file.pathExtension == "yaml" {
            let rubric = try parseRubric(try read(file), file: "rubrics/\(file.lastPathComponent)")
            guard rubric.id == file.deletingPathExtension().lastPathComponent else {
                throw EvalSuiteError.invalidField(file: "rubrics/\(file.lastPathComponent)", field: "id", reason: "must match its file name")
            }
            rubrics[rubric.id] = rubric
        }
        return rubrics
    }

    static func loadLabels(_ folder: URL, rubrics: [String: EvalRubric]) throws -> [EvalJudgeLabel] {
        try children(of: folder).filter { $0.pathExtension == "yaml" }.map {
            try parseLabel(try read($0), file: "rubrics/labels/\($0.lastPathComponent)", rubrics: rubrics)
        }
    }

    static func checkFiles(of parsed: EvalCase, in folder: URL, file: String) throws {
        for (field, path) in [("hiddenTests", parsed.hiddenTests), ("plantedPatch", parsed.plantedPatch)] {
            guard let path else { continue }
            guard !path.hasPrefix("/"), !path.split(separator: "/").contains("..") else {
                throw EvalSuiteError.invalidField(file: file, field: field, reason: "must be a path inside the case folder")
            }
            guard FileManager.default.fileExists(atPath: folder.appending(path: path).path) else {
                throw EvalSuiteError.invalidField(file: file, field: field, reason: "points at \(path), which doesn’t exist")
            }
        }
    }

    static func mapping(_ text: String, file: String) throws -> EvalFields {
        let parsed: Any?
        do { parsed = try Yams.load(yaml: text) } catch { throw EvalSuiteError.unreadable(file: file, reason: "\(error)") }
        guard let values = parsed as? [String: Any] else { throw EvalSuiteError.unreadable(file: file, reason: "the top level must be a mapping") }
        return EvalFields(file: file, values: values)
    }

    static func read(_ file: URL) throws -> String {
        do { return try String(contentsOf: file, encoding: .utf8) } catch {
            throw EvalSuiteError.unreadable(file: file.lastPathComponent, reason: error.localizedDescription)
        }
    }

    static func children(of folder: URL) throws -> [URL] {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func isDirectory(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
    }

    static func relative(_ file: URL, to repository: URL) -> String {
        let base = repository.standardizedFileURL.path
        let path = file.standardizedFileURL.path
        return path.hasPrefix(base + "/") ? String(path.dropFirst(base.count + 1)) : path
    }
}
