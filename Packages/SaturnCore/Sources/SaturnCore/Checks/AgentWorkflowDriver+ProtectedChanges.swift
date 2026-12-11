import Foundation
import GRDB

extension AgentWorkflowDriver {
    nonisolated static let testChangeTag = "test-change"

    func pinProtectedChanges(of session: AgentSession, protectedPaths: [String], runId: Int64, git: GitClient) async {
        guard let worktree = session.agent.worktreeURL, let base = session.agent.baseBranch else { return }
        let changes = await ProtectedChanges.find(in: worktree, base: base, protectedPaths: protectedPaths, git: git)
        guard !changes.isEmpty else { return }
        let agentName = displayName(of: session.agent)
        let agentID = session.id
        let now = Date()
        try? await runtime.database.writer.write { db in
            let existing = try Pin.filter(Column("runId") == runId).fetchAll(db)
            for change in changes where !existing.contains(where: { $0.file == change.path && $0.tags.contains(Self.testChangeTag) && $0.status == .open }) {
                var pin = Pin(
                    runId: runId, agentId: agentID, file: change.path, startLine: change.line, endLine: change.line,
                    side: change.deleted ? .old : .new,
                    title: change.deleted ? "Test deleted: \(change.path)" : "Test changed: \(change.path)",
                    tags: [Self.testChangeTag],
                    explanation: "\(agentName) \(change.deleted ? "deleted" : "changed") an existing protected file (it matches “\(change.pattern)”). Check that the test still verifies what it should and wasn’t weakened to make the checks pass.",
                    createdAt: now, updatedAt: now
                )
                try pin.insert(db)
            }
        }
    }
}
