import Foundation

public struct LiveExplorerRun: Codable, Sendable, Hashable {
    public enum Phase: String, Codable, Sendable, Hashable {
        case mapping, writing, saving
    }

    public var phase: Phase
    public var done: Int
    public var total: Int
    public var startedAt: Date
    public var error: String?
    public private(set) var recent: [ExplorerActivity]

    public static let recentLimit = 50

    public init(phase: Phase, done: Int = 0, total: Int = 0, startedAt: Date, error: String? = nil, recent: [ExplorerActivity] = []) {
        self.phase = phase
        self.done = done
        self.total = total
        self.startedAt = startedAt
        self.error = error
        self.recent = Array(recent.suffix(Self.recentLimit))
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        phase = try container.decode(Phase.self, forKey: .phase)
        done = try container.decode(Int.self, forKey: .done)
        total = try container.decode(Int.self, forKey: .total)
        startedAt = try container.decode(Date.self, forKey: .startedAt)
        error = try container.decodeIfPresent(String.self, forKey: .error)
        recent = Array((try container.decodeIfPresent([ExplorerActivity].self, forKey: .recent) ?? []).suffix(Self.recentLimit))
    }

    public mutating func record(_ activity: ExplorerActivity) {
        recent.append(activity)
        if recent.count > Self.recentLimit { recent.removeFirst(recent.count - Self.recentLimit) }
    }
}

enum ExplorerProgress: Sendable {
    case step(LiveExplorerRun.Phase, done: Int, total: Int)
    case activity(ExplorerActivity)
}

struct ExplorerGenerator: Sendable {
    typealias Progress = @Sendable (ExplorerProgress) async -> Void

    var database: AppDatabase
    var git: GitClient
    var model: ExplorerModel
    var projectId: Int64
    var repository: URL
    var scratch: URL
    var batchSize = 6
    var now: @Sendable () -> Date = { Date() }

    struct PageReply: Decodable {
        struct Entry: Decodable {
            var id: String
            var notes: String
            var page: ExplorerPage

            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: CodingKeys.self)
                id = try container.decode(String.self, forKey: .id).trimmingCharacters(in: .whitespacesAndNewlines)
                notes = try container.decode(.notes, or: "")
                page = try container.decode(.page, or: ExplorerPage())
            }

            enum CodingKeys: String, CodingKey { case id, notes, page }
        }

        var items: [Entry]
    }

    func generate(commit: String, progress: @escaping Progress) async throws -> ExplorerSnapshot {
        let checkout = scratch.appending(path: "explorer-\(projectId)-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try await git.run(["worktree", "add", "--detach", checkout.path, commit], in: repository)
        do {
            let snapshot = try await generate(commit: commit, in: checkout, progress: progress)
            await removeCheckout(checkout)
            return snapshot
        } catch {
            await removeCheckout(checkout)
            throw error
        }
    }

    private func generate(commit: String, in checkout: URL, progress: @escaping Progress) async throws -> ExplorerSnapshot {
        await progress(.step(.mapping, done: 0, total: 1))
        let previous = try database.explorerItems(projectId: projectId).map(ExplorerMapEntry.init)
        let map = try await model.ask(ExplorerPrompts.map(commit: commit, previous: previous), in: checkout, as: ExplorerMap.self, activity: relay(progress)).cleaned()
        let hashes = try await blobHashes(of: Set(map.items.flatMap(\.files)), at: commit)
        let drafts = map.items.map { entry in
            var entry = entry
            entry.files = entry.files.filter { hashes[$0] != nil }
            return ExplorerDraft(entry: entry, fileHashes: entry.files.reduce(into: [:]) { $0[$1] = hashes[$1] })
        }
        await progress(.step(.mapping, done: 1, total: 1))
        try Task.checkCancellation()

        let plan = ExplorerPlan.make(drafts: drafts, stored: try database.explorerItems(projectId: projectId), now: now())
        let outline = drafts.map(\.entry)
        var written: [ExplorerItem] = []
        await progress(.step(.writing, done: 0, total: plan.toWrite.count))
        for start in stride(from: 0, to: plan.toWrite.count, by: batchSize) {
            let batch = Array(plan.toWrite[start..<min(start + batchSize, plan.toWrite.count)])
            written += try await write(batch, outline: outline, in: checkout, progress: progress)
            await progress(.step(.writing, done: written.count, total: plan.toWrite.count))
        }
        try Task.checkCancellation()

        await progress(.step(.saving, done: 0, total: 1))
        let snapshot = ExplorerSnapshot(projectId: projectId, commit: commit, generatedAt: now(), model: model.model, itemCount: drafts.count)
        try Task.checkCancellation()
        try database.commitExplorer(ExplorerSave(snapshot: snapshot, written: written, mapUpdates: plan.mapUpdates, deletions: plan.deletions))
        await progress(.step(.saving, done: 1, total: 1))
        return snapshot
    }

    private func write(_ batch: [ExplorerDraft], outline: [ExplorerMapEntry], in checkout: URL, progress: @escaping Progress) async throws -> [ExplorerItem] {
        let prompt = ExplorerPrompts.write(items: batch.map(\.entry), map: outline)
        let reply = try await model.ask(prompt, in: checkout, as: PageReply.self, activity: relay(progress))
        let byId = Dictionary(reply.items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let date = now()
        return try batch.map { draft in
            guard let page = byId[draft.entry.id] else {
                throw ExplorerError.badReply("The model left out the page for \(draft.entry.id).")
            }
            return draft.item(projectId: projectId, notes: page.notes, page: page.page, at: date)
        }
    }

    private func relay(_ progress: @escaping Progress) -> ExplorerModel.Activity {
        { await progress(.activity($0)) }
    }

    func blobHashes(of files: Set<String>, at commit: String) async throws -> [String: String] {
        var hashes: [String: String] = [:]
        let sorted = files.sorted()
        for start in stride(from: 0, to: sorted.count, by: 200) {
            let chunk = Array(sorted[start..<min(start + 200, sorted.count)])
            let output = try await git.run(["ls-tree", "-r", "-z", commit, "--"] + chunk, in: repository)
            for record in output.split(separator: "\0") {
                guard let tab = record.firstIndex(of: "\t") else { continue }
                let fields = record[..<tab].split(separator: " ")
                guard fields.count == 3, fields[1] == "blob" else { continue }
                hashes[String(record[record.index(after: tab)...])] = String(fields[2])
            }
        }
        return hashes
    }

    private func removeCheckout(_ checkout: URL) async {
        let git = git
        let repository = repository
        await Task.detached {
            _ = try? await git.execute(["worktree", "remove", "--force", checkout.path], in: repository)
            try? FileManager.default.removeItem(at: checkout)
            _ = try? await git.execute(["worktree", "prune"], in: repository)
        }.value
    }
}
