import Foundation
import GRDB

extension AppDatabase {
    @discardableResult
    public func setStopped(chatId: Int64, at date: Date?) throws -> Chat? {
        try writer.write { db in
            try db.execute(sql: "UPDATE task SET stoppedAt = ?, updatedAt = ? WHERE id = ?", arguments: [date, date ?? Date(), chatId])
            return try Chat.fetchOne(db, key: chatId)
        }
    }
}

extension ChatSession {
    @discardableResult
    public func stopTask(_ chat: Chat, now: Date = .now) async throws -> Date {
        guard let chatId = chat.id else { throw ChatActionError.notFound }
        for run in try activeRuns(taskId: chatId) where run.status == .running {
            try await engine.pause(run)
        }
        for session in liveTaskSessions(chatId: chatId) {
            session.stop()
        }
        return try database.setStopped(chatId: chatId, at: now)?.stoppedAt ?? now
    }

    func resumeIfStopped(chatId: Int64) throws {
        guard try database.task(id: chatId)?.isStopped == true else { return }
        try database.setStopped(chatId: chatId, at: nil)
        for run in try activeRuns(taskId: chatId) where run.status == .paused {
            try engine.resume(run)
        }
    }

    private func activeRuns(taskId: Int64) throws -> [Run] {
        try database.runs(taskId: taskId).map { engine.runs[$0.id ?? -1] ?? $0 }.filter(\.isActive)
    }

    private func liveTaskSessions(chatId: Int64) -> [AgentSession] {
        let activeLoaded = runtime.activeLoadedSessionsByID()
        guard !activeLoaded.isEmpty else { return [] }
        let owner = (try? database.chatOwner(taskId: chatId)) ?? nil
        let workers = (try? database.workerAgents(taskId: chatId)) ?? []
        return ([owner].compactMap(\.self) + workers).compactMap { $0.id.flatMap { activeLoaded[$0] } }
    }
}
