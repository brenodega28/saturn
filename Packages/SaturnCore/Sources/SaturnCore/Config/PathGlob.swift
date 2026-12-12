import Foundation

public struct PathGlob: Sendable, Hashable {
    public let pattern: String
    private let expression: String
    private let matchesBasename: Bool

    public init(_ pattern: String) {
        let trimmed = pattern.hasPrefix("/") ? String(pattern.dropFirst()) : pattern
        let directoryPattern = trimmed.hasSuffix("/") ? trimmed + "**" : trimmed
        self.pattern = pattern
        self.matchesBasename = !directoryPattern.contains("/")
        self.expression = "^" + Self.translate(directoryPattern) + "$"
    }

    public func matches(_ path: String) -> Bool {
        let normalized = path.hasPrefix("./") ? String(path.dropFirst(2)) : path
        if test(normalized) { return true }
        if matchesBasename, let name = normalized.split(separator: "/").last { return test(String(name)) }
        return false
    }

    private func test(_ candidate: String) -> Bool {
        candidate.range(of: expression, options: .regularExpression) != nil
    }

    private static func translate(_ glob: String) -> String {
        var result = ""
        var characters = Array(glob)[...]
        while let character = characters.popFirst() {
            switch character {
            case "*":
                if characters.first == "*" {
                    characters.removeFirst()
                    if characters.first == "/" {
                        characters.removeFirst()
                        result += "(?:.*/)?"
                    } else {
                        result += ".*"
                    }
                } else {
                    result += "[^/]*"
                }
            case "?":
                result += "[^/]"
            default:
                result += NSRegularExpression.escapedPattern(for: String(character))
            }
        }
        return result
    }
}
