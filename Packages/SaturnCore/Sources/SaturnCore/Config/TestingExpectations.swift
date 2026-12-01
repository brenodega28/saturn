import Foundation
import Yams

public struct TestingExpectations: Sendable, Hashable, Codable {
    public static let fileName = "testing.yaml"

    public enum Expectation: String, Sendable, Hashable, Codable, CaseIterable {
        case unit, integration, e2e, screenshots
        case useApp = "use_app"

        var requirement: String {
            switch self {
            case .unit: "Unit tests for new logic."
            case .integration: "Integration tests against real dependencies (database, services), not mocks."
            case .e2e: "End-to-end tests of the user flow the change touches."
            case .screenshots: "For UI changes, screenshots attached with `\(HandoffTool.attachEvidence.qualifiedName)`."
            case .useApp: "Run the app and use the changed feature yourself."
            }
        }
    }

    public var expectations: [Expectation]
    public var notes: String?
    public var unknownValues: [String] = []

    public init(expectations: [Expectation], notes: String? = nil) {
        self.expectations = expectations
        self.notes = notes
    }

    enum CodingKeys: String, CodingKey {
        case expectations, notes
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let values = try container.decodeIfPresent([String].self, forKey: .expectations) ?? []
        self.expectations = []
        for value in values.map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if let expectation = Expectation(rawValue: value.lowercased()) {
                if !expectations.contains(expectation) { expectations.append(expectation) }
            } else {
                unknownValues.append(value)
            }
        }
        self.notes = try container.decodeIfPresent(String.self, forKey: .notes)?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(expectations, forKey: .expectations)
        try container.encodeIfPresent(notes, forKey: .notes)
    }

    public var isYolo: Bool { expectations.isEmpty }

    public func expects(_ expectation: Expectation) -> Bool { expectations.contains(expectation) }

    public var problems: [String] {
        let allowed = Expectation.allCases.map(\.rawValue).joined(separator: ", ")
        return unknownValues.map { "expectation “\($0)” isn’t one of \(allowed)" }
    }

    public var promptBlock: String {
        var lines = ["## Testing expectations"]
        if isYolo {
            lines.append("This project is in yolo mode: nothing is required beyond the project’s checks.")
        } else {
            lines.append("Every change must include:")
            lines += expectations.map { "- \($0.requirement)" }
        }
        if let notes { lines.append(notes) }
        return lines.joined(separator: "\n")
    }

    public var qaGuide: String {
        isYolo ? promptBlock : promptBlock + "\n\nVerify exactly these expectations: fail the check if one is missing, and don’t demand anything they don’t list."
    }

    public static var relativePath: String { "\(ProjectConfig.directoryName)/\(fileName)" }

    public static func file(in repository: URL) -> URL {
        ProjectConfig.directory(in: repository).appending(path: fileName)
    }

    public static func load(repository: URL) -> TestingExpectations? {
        guard let text = try? String(contentsOf: file(in: repository), encoding: .utf8) else { return nil }
        return try? YAMLDecoder().decode(TestingExpectations.self, from: text)
    }
}
