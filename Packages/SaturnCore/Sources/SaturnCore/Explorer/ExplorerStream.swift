import Foundation

public struct ExplorerActivity: Codable, Sendable, Hashable {
    public var at: Date
    public var tool: String
    public var detail: String

    public init(at: Date, tool: String, detail: String) {
        self.at = at
        self.tool = tool
        self.detail = detail
    }
}

enum ExplorerStream {
    static let detailLimit = 200

    struct Result: Equatable {
        var text: String
        var isError: Bool
    }

    private struct Event: Decodable {
        struct Message: Decodable {
            var content: [Block]?
        }

        struct Block: Decodable {
            var type: String?
            var name: String?
            var input: JSONValue?
        }

        var type: String?
        var message: Message?
        var result: String?
        var isError: Bool?

        enum CodingKeys: String, CodingKey {
            case type, message, result
            case isError = "is_error"
        }
    }

    static func activities(in line: some StringProtocol, at date: Date) -> [ExplorerActivity] {
        guard let event = decode(line), event.type == "assistant" else { return [] }
        return (event.message?.content ?? []).compactMap { block in
            guard block.type == "tool_use", let name = block.name, !name.isEmpty else { return nil }
            return ExplorerActivity(at: date, tool: name, detail: detail(tool: name, input: block.input?.objectFields ?? [:]))
        }
    }

    static func result(in output: String) -> Result? {
        output.split(whereSeparator: \.isNewline).reversed().lazy.compactMap { line -> Result? in
            guard let event = decode(line), event.type == "result" else { return nil }
            return Result(text: event.result ?? "", isError: event.isError ?? false)
        }.first
    }

    static func detail(tool: String, input: [String: JSONValue]) -> String {
        let keys: [String] = switch tool {
        case "Bash": ["command"]
        case "Read", "Edit", "Write", "MultiEdit": ["file_path"]
        case "Grep", "Glob": ["pattern"]
        default: []
        }
        let preferred = keys.lazy.compactMap { input[$0]?.string }.first
        let fallback = input.keys.sorted().lazy.compactMap { input[$0]?.string }.first
        return oneLine(preferred ?? fallback ?? "")
    }

    static func oneLine(_ text: String) -> String {
        let collapsed = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.count > detailLimit else { return collapsed }
        return String(collapsed.prefix(detailLimit - 1)) + "…"
    }

    private static func decode(_ line: some StringProtocol) -> Event? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("{") else { return nil }
        return try? JSONDecoder().decode(Event.self, from: Data(trimmed.utf8))
    }
}

private extension JSONValue {
    var objectFields: [String: JSONValue]? {
        if case .object(let fields) = self { return fields }
        return nil
    }
}
