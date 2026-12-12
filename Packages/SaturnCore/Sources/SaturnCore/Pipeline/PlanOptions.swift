import Foundation
import GRDB

public enum PlanOptionsError: Error, LocalizedError, Equatable {
    case notOwnerChat

    public var errorDescription: String? {
        switch self {
        case .notOwnerChat: "Plan options apply to Commander and General chats only"
        }
    }
}

public struct PlanOptionsNote: Equatable, Sendable {
    public var mode: PlanMode?
    public var grill: GrillLevel?

    public mutating func merge(_ other: PlanOptionsNote) {
        mode = other.mode ?? mode
        grill = other.grill ?? grill
    }

    public var text: String? {
        let changes = [
            mode.map { "switched to \($0.title) mode" },
            grill.map { "set the grill level to \($0.title)" },
        ].compactMap(\.self)
        guard !changes.isEmpty else { return nil }
        let guides = [mode.map(PlanGuide.mode), grill.map(PlanGuide.grill)].compactMap(\.self)
        return "Saturn note (not written by the user): the user \(changes.joined(separator: " and "))." + "\n\n" + guides.joined(separator: "\n")
    }
}

extension AppDatabase {
    public func setPlanOptions(mode: PlanMode?, grill: GrillLevel?, chatId: Int64) throws {
        try writer.write { db in
            if let mode { try db.execute(sql: "UPDATE task SET planMode = ? WHERE id = ?", arguments: [mode.rawValue, chatId]) }
            if let grill { try db.execute(sql: "UPDATE task SET grillLevel = ? WHERE id = ?", arguments: [grill.rawValue, chatId]) }
        }
    }
}

extension ChatSession {
    public func setPlanOptions(mode: PlanMode?, grill: GrillLevel?, for chat: Chat) throws {
        guard let id = chat.id else { throw ChatActionError.notFound }
        guard chat.isMainChat else { throw PlanOptionsError.notOwnerChat }
        let current = try database.task(id: id) ?? chat
        let change = PlanOptionsNote(
            mode: mode.flatMap { $0 == current.effectivePlanMode ? nil : $0 },
            grill: grill.flatMap { $0 == current.effectiveGrillLevel ? nil : $0 }
        )
        try database.setPlanOptions(mode: mode, grill: grill, chatId: id)
        guard change.text != nil, ownerSession(for: current) != nil else { return }
        pendingPlanNotes[id, default: PlanOptionsNote()].merge(change)
    }

    func takePlanNote(chatId: Int64) -> String? {
        pendingPlanNotes.removeValue(forKey: chatId)?.text
    }
}
