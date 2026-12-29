import Foundation
import GRDB

extension AppDatabase {
    public func tasks(dependingOn taskId: Int64) throws -> [Chat] {
        try writer.read { db in
            try Chat.fetchAll(db, sql: """
                SELECT * FROM task
                WHERE dependsOnTaskIds IS NOT NULL
                  AND EXISTS (SELECT 1 FROM json_each(task.dependsOnTaskIds) WHERE json_each.value = ?)
                ORDER BY id
                """, arguments: [taskId])
        }
    }

    public func waitingTasks() throws -> [Chat] {
        try writer.read { db in
            try Chat.fetchAll(db, sql: """
                SELECT * FROM task
                WHERE dependsOnTaskIds IS NOT NULL AND dependsOnTaskIds != '[]' AND closedAt IS NULL
                  AND NOT EXISTS (SELECT 1 FROM run WHERE run.taskId = task.id)
                ORDER BY id
                """)
        }
    }

    public func hasMerged(taskId: Int64) throws -> Bool {
        try writer.read { db in
            try Bool.fetchOne(db, sql: "SELECT EXISTS (SELECT 1 FROM run WHERE taskId = ? AND mergedAt IS NOT NULL)", arguments: [taskId]) ?? false
        }
    }

    public func setDependencies(taskId: Int64, on dependencies: [Int64]) throws {
        let ids = Array(Set(dependencies)).sorted()
        let json = ids.isEmpty ? nil : String(decoding: try JSONEncoder().encode(ids), as: UTF8.self)
        try writer.write { db in
            try db.execute(sql: "UPDATE task SET dependsOnTaskIds = ? WHERE id = ?", arguments: [json, taskId])
        }
    }

    public func unmergedDependencies(of task: Chat) throws -> [Chat] {
        guard task.isTask, !task.isClosed, let ids = task.dependsOnTaskIds, !ids.isEmpty, let taskId = task.id,
              try runs(taskId: taskId).isEmpty else { return [] }
        return try ids.compactMap { id in
            guard let dependency = try self.task(id: id), try !hasMerged(taskId: id) else { return nil }
            return dependency
        }
    }

    public func waitingOn(_ task: Chat) -> [String] {
        ((try? unmergedDependencies(of: task)) ?? []).map(\.title)
    }

    public func openDependents(of taskId: Int64) throws -> [Chat] {
        if try task(id: taskId)?.isMajorTask == true { return try openMembers(ofMajorTask: taskId) }
        guard try !hasMerged(taskId: taskId) else { return [] }
        var seen: Set<Int64> = [taskId]
        var ordered: [Chat] = []
        func visit(_ id: Int64) throws {
            for dependent in try tasks(dependingOn: id) where !dependent.isClosed {
                guard let dependentId = dependent.id, try runs(taskId: dependentId).isEmpty,
                      seen.insert(dependentId).inserted else { continue }
                ordered.append(dependent)
                try visit(dependentId)
            }
        }
        try visit(taskId)
        return ordered
    }

    public func openMembers(ofMajorTask majorTaskId: Int64) throws -> [Chat] {
        try tasks(majorTaskId: majorTaskId).filter { member in
            guard let memberId = member.id, !member.isClosed else { return false }
            return try !hasMerged(taskId: memberId)
        }
    }
}

public enum TaskDependencyError: Error, LocalizedError, Equatable {
    case hasDependents([String])

    public var errorDescription: String? {
        switch self {
        case .hasDependents(let titles):
            "These tasks wait on this one: \(titles.map { "“\($0)”" }.joined(separator: ", ")). Close or delete them too, or keep this task."
        }
    }
}

extension ChatSession {
    static func startedNote(_ task: Chat) -> String {
        "Started \(task.title): everything it waited on has merged."
    }

    public func startReadyDependents(afterMerging taskId: Int64) async {
        let dependents = (try? database.tasks(dependingOn: taskId)) ?? []
        for dependent in dependents {
            await startIfReady(dependent)
        }
    }

    public func startReadyTasks() async {
        for task in (try? database.waitingTasks()) ?? [] {
            await startIfReady(task)
        }
    }

    func isReady(_ task: Chat) throws -> Bool {
        guard task.isTask, !task.isClosed, let taskId = task.id, let ids = task.dependsOnTaskIds, !ids.isEmpty,
              try database.runs(taskId: taskId).isEmpty else { return false }
        return try database.unmergedDependencies(of: task).isEmpty
    }

    func startIfReady(_ task: Chat) async {
        guard let taskId = task.id, let current = try? database.task(id: taskId), (try? isReady(current)) == true,
              startingDependents.insert(taskId).inserted else { return }
        defer { startingDependents.remove(taskId) }
        do {
            try await startWaitingTask(current)
        } catch {
            _ = try? database.insert(ChatMessage(
                projectId: current.projectId, taskId: taskId, kind: .note,
                text: "Everything this task waited on has merged, but its run didn’t start: \(error.localizedDescription)", createdAt: .now
            ))
        }
    }

    private func startWaitingTask(_ task: Chat) async throws {
        guard let taskId = task.id, let project = try database.project(id: task.projectId) else { throw ChatActionError.notFound }
        try await driver.ensureServer()
        let owner = try ownerSession(for: task, in: project, seeding: false)
        defer { seed(owner, for: task) }
        _ = try await start(RunLaunch(taskId: taskId, title: task.title, brief: task.body), in: project) {}
        let note = Self.startedNote(task)
        try database.insert(ChatMessage(projectId: task.projectId, taskId: taskId, kind: .note, text: note, createdAt: .now))
        if let parentId = task.parentChatId, let parent = try database.task(id: parentId) {
            try database.insert(ChatMessage(projectId: parent.projectId, taskId: parentId, kind: .note, text: note, createdAt: .now))
        }
    }

    public func refuseClosing(_ task: Chat, withDependents: Bool) throws -> [Chat] {
        guard let taskId = task.id else { return [] }
        let dependents = try database.openDependents(of: taskId)
        if !dependents.isEmpty, !withDependents { throw TaskDependencyError.hasDependents(dependents.map(\.title)) }
        return dependents
    }

    @discardableResult
    public func close(
        _ task: Chat, as reason: RequestCloseReason, withDependents: Bool, in project: Project, git: GitClient, now: Date = .now
    ) async throws -> Chat {
        let dependents = try refuseClosing(task, withDependents: withDependents)
        try refuseActiveRuns(of: [task] + (task.isMajorTask ? dependents : []))
        if task.isMajorTask {
            try await closeMembers(dependents, as: reason, git: git, now: now)
        } else {
            try await deleteDependents(dependents, git: git)
        }
        return try await close(task, as: reason, in: project, git: git, now: now)
    }

    public func delete(_ chat: Chat, withDependents: Bool, in project: Project, git: GitClient) async throws {
        let dependents = try refuseClosing(chat, withDependents: withDependents)
        try refuseActiveRuns(of: [chat] + (chat.isMajorTask ? dependents : []))
        try await deleteDependents(dependents, git: git)
        try await delete(chat, in: project, git: git)
    }

    private func refuseActiveRuns(of tasks: [Chat]) throws {
        for taskId in tasks.compactMap(\.id) where try hasActiveRun(taskId: taskId) {
            throw ChatSessionError.runInProgress
        }
    }

    private func closeMembers(_ members: [Chat], as reason: RequestCloseReason, git: GitClient, now: Date) async throws {
        for member in members {
            guard let project = try database.project(id: member.projectId) else { continue }
            try await close(member, as: reason, in: project, git: git, now: now)
        }
    }

    private func deleteDependents(_ dependents: [Chat], git: GitClient) async throws {
        for dependent in dependents.reversed() {
            guard let project = try database.project(id: dependent.projectId) else { continue }
            try await delete(dependent, in: project, git: git)
        }
    }
}
