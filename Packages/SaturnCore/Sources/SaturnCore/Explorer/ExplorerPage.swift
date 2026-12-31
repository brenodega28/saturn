import Foundation

public struct ExplorerPage: Codable, Sendable, Hashable {
    public struct Stat: Codable, Sendable, Hashable {
        public var k: String
        public var v: String

        public init(k: String, v: String) {
            self.k = k
            self.v = v
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            k = try container.decode(.k, or: "")
            v = try container.decodeLenientString(.v) ?? ""
        }
    }

    public enum SectionKind: String, Codable, Sendable, Hashable, CaseIterable {
        case table, list, text, code

        public init(from decoder: Decoder) throws {
            self = SectionKind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .text
        }
    }

    public struct Section: Codable, Sendable, Hashable {
        public var id: String
        public var title: String
        public var kind: SectionKind
        public var columns: [String]?
        public var rows: [[String]]?
        public var items: [String]?
        public var text: String?

        public init(
            id: String, title: String, kind: SectionKind, columns: [String]? = nil, rows: [[String]]? = nil, items: [String]? = nil, text: String? = nil
        ) {
            self.id = id
            self.title = title
            self.kind = kind
            self.columns = columns
            self.rows = rows
            self.items = items
            self.text = text
        }

        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decode(.title, or: "")
            id = try container.decodeIfPresent(String.self, forKey: .id) ?? title
            kind = try container.decode(.kind, or: .text)
            columns = try container.decodeIfPresent([String].self, forKey: .columns)
            rows = try container.decodeIfPresent([[String]].self, forKey: .rows)
            items = try container.decodeIfPresent([String].self, forKey: .items)
            text = try container.decodeIfPresent(String.self, forKey: .text)
        }
    }

    public struct Use: Codable, Sendable, Hashable {
        public var itemId: String
        @EmptyWhenMissing public var how: String

        public init(itemId: String, how: String) {
            self.itemId = itemId
            self.how = how
        }
    }

    public struct StoredIn: Codable, Sendable, Hashable {
        public var name: String
        @EmptyWhenMissing public var detail: String

        public init(name: String, detail: String) {
            self.name = name
            self.detail = detail
        }
    }

    @EmptyWhenMissing public var about: String
    @EmptyWhenMissing public var stats: [Stat]
    @EmptyWhenMissing public var sections: [Section]
    @EmptyWhenMissing public var usedBy: [Use]
    public var storedIn: StoredIn?

    public init(about: String = "", stats: [Stat] = [], sections: [Section] = [], usedBy: [Use] = [], storedIn: StoredIn? = nil) {
        self.about = about
        self.stats = stats
        self.sections = sections
        self.usedBy = usedBy
        self.storedIn = storedIn
    }
}

extension KeyedDecodingContainer {
    func decodeLenientString(_ key: Key) throws -> String? {
        if let text = try? decodeIfPresent(String.self, forKey: key) { return text }
        if let number = try? decodeIfPresent(Int.self, forKey: key) { return String(number) }
        if let number = try? decodeIfPresent(Double.self, forKey: key) { return String(number) }
        return nil
    }
}
