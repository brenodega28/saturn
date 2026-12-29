import Foundation

public struct ExplorerMapEntry: Codable, Sendable, Hashable {
    public var id: String
    public var parentId: String?
    public var part: String
    public var level: ExplorerLevel
    public var kind: String
    public var kindLabel: String
    public var tone: ExplorerTone
    public var name: String
    public var sub: String?
    public var path: String?
    public var line: Int?
    public var files: [String]
    public var links: [ExplorerLink]

    public init(
        id: String, parentId: String? = nil, part: String, level: ExplorerLevel, kind: String, kindLabel: String, tone: ExplorerTone,
        name: String, sub: String? = nil, path: String? = nil, line: Int? = nil, files: [String] = [], links: [ExplorerLink] = []
    ) {
        self.id = id
        self.parentId = parentId
        self.part = part
        self.level = level
        self.kind = kind
        self.kindLabel = kindLabel
        self.tone = tone
        self.name = name
        self.sub = sub
        self.path = path
        self.line = line
        self.files = files
        self.links = links
    }

    public init(_ item: ExplorerItem) {
        self.init(
            id: item.id, parentId: item.parentId, part: item.part, level: item.level, kind: item.kind, kindLabel: item.kindLabel,
            tone: item.tone, name: item.name, sub: item.sub, path: item.path, line: item.line, files: item.files, links: item.links
        )
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id).trimmingCharacters(in: .whitespacesAndNewlines)
        parentId = try container.decodeIfPresent(String.self, forKey: .parentId)?.nilIfBlank
        part = try container.decode(.part, or: "")
        level = (try? container.decodeIfPresent(ExplorerLevel.self, forKey: .level)) ?? .item
        kind = try container.decode(.kind, or: "")
        kindLabel = try container.decodeIfPresent(String.self, forKey: .kindLabel) ?? kind
        tone = (try? container.decodeIfPresent(ExplorerTone.self, forKey: .tone)) ?? .neutral
        name = try container.decodeIfPresent(String.self, forKey: .name) ?? id
        sub = try container.decodeIfPresent(String.self, forKey: .sub)?.nilIfBlank
        path = try container.decodeIfPresent(String.self, forKey: .path)?.nilIfBlank
        line = try? container.decodeIfPresent(Int.self, forKey: .line)
        files = try container.decode(.files, or: [])
        links = try container.decode(.links, or: [])
    }
}

public struct ExplorerMap: Codable, Sendable, Hashable {
    public var items: [ExplorerMapEntry]

    public init(items: [ExplorerMapEntry]) {
        self.items = items
    }

    public func cleaned() throws -> ExplorerMap {
        var seen = Set<String>()
        var entries: [ExplorerMapEntry] = []
        for entry in items where !entry.id.isEmpty {
            guard seen.insert(entry.id).inserted else { throw ExplorerError.badReply("The map lists \(entry.id) twice.") }
            entries.append(entry)
        }
        guard !entries.isEmpty else { throw ExplorerError.badReply("The map has no items.") }
        let ids = seen
        return ExplorerMap(items: entries.map { entry in
            var entry = entry
            if let parent = entry.parentId, !ids.contains(parent) || parent == entry.id { entry.parentId = nil }
            entry.links = entry.links.filter { ids.contains($0.to) && $0.to != entry.id }
            var files = Set<String>()
            entry.files = entry.files.map(Self.relativePath).filter { !$0.isEmpty && files.insert($0).inserted }
            return entry
        })
    }

    static func relativePath(_ path: String) -> String {
        var path = path.trimmingCharacters(in: .whitespacesAndNewlines)
        while path.hasPrefix("./") { path.removeFirst(2) }
        while path.hasPrefix("/") { path.removeFirst() }
        return path
    }
}

public struct ExplorerDraft: Sendable, Hashable {
    public var entry: ExplorerMapEntry
    public var fileHashes: [String: String]

    public init(entry: ExplorerMapEntry, fileHashes: [String: String]) {
        self.entry = entry
        self.fileHashes = fileHashes
    }

    public func item(projectId: Int64, notes: String, page: ExplorerPage, at date: Date) -> ExplorerItem {
        ExplorerItem(
            projectId: projectId, id: entry.id, parentId: entry.parentId, part: entry.part, level: entry.level, kind: entry.kind,
            kindLabel: entry.kindLabel, tone: entry.tone, name: entry.name, sub: entry.sub, path: entry.path, line: entry.line,
            files: entry.files, fileHashes: fileHashes, notes: notes, page: page, links: entry.links, updatedAt: date
        )
    }

    func needsPage(comparedTo stored: ExplorerItem) -> Bool {
        stored.files != entry.files || stored.fileHashes != fileHashes
    }

    func isSameContent(as stored: ExplorerItem) -> Bool {
        !entry.files.isEmpty && stored.files == entry.files && stored.fileHashes == fileHashes
            && stored.name == entry.name && stored.kind == entry.kind && stored.level == entry.level
    }

    func mapFieldsDiffer(from stored: ExplorerItem) -> Bool {
        item(projectId: stored.projectId, notes: stored.notes, page: stored.page, at: stored.updatedAt) != stored
    }
}

public struct ExplorerPlan: Sendable, Hashable {
    public var toWrite: [ExplorerDraft]
    public var mapUpdates: [ExplorerItem]
    public var deletions: [String]
    public var unchanged: [String]

    public static func make(drafts: [ExplorerDraft], stored: [ExplorerItem], now: Date) -> ExplorerPlan {
        let storedById = Dictionary(stored.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var plan = ExplorerPlan(toWrite: [], mapUpdates: [], deletions: [], unchanged: [])
        let draftIds = Set(drafts.map(\.entry.id))
        var orphans = stored.filter { !draftIds.contains($0.id) }
        for draft in drafts {
            guard let existing = storedById[draft.entry.id], !draft.needsPage(comparedTo: existing) else {
                if storedById[draft.entry.id] == nil,
                   let index = orphans.firstIndex(where: { draft.isSameContent(as: $0) }) {
                    let moved = orphans.remove(at: index)
                    plan.mapUpdates.append(draft.item(projectId: moved.projectId, notes: moved.notes, page: moved.page, at: now))
                } else {
                    plan.toWrite.append(draft)
                }
                continue
            }
            if draft.mapFieldsDiffer(from: existing) {
                plan.mapUpdates.append(draft.item(projectId: existing.projectId, notes: existing.notes, page: existing.page, at: now))
            } else {
                plan.unchanged.append(existing.id)
            }
        }
        let kept = Set(drafts.map(\.entry.id))
        plan.deletions = stored.map(\.id).filter { !kept.contains($0) }.sorted()
        return plan
    }
}

public enum ExplorerError: Error, LocalizedError, Sendable, Equatable {
    case alreadyRunning
    case unavailable(String)
    case badReply(String)
    case modelFailed(String)

    public var errorDescription: String? {
        switch self {
        case .alreadyRunning: "The Explorer is already being generated for this project."
        case .unavailable(let message), .badReply(let message), .modelFailed(let message): message
        }
    }
}
