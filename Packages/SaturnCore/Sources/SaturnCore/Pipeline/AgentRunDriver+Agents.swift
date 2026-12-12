import Foundation
import GRDB

extension AgentRunDriver {
    func deliverQuestions(_ batch: [RelayedQuestion], runId: Int64) {
        if let run = try? runtime.database.run(id: runId),
           let owner = try? runtime.database.chatOwner(taskId: run.taskId),
           !batch.contains(where: { $0.agentId == owner.id }),
           let session = runtime.session(for: owner) {
            #if DEBUG
            traceDelivery(batch, runId: runId, to: "owner")
            #endif
            session.send(QuestionRelay.message(for: batch))
            return
        }
        #if DEBUG
        traceDelivery(batch, runId: runId, to: "user_chat")
        #endif
        for question in batch {
            logged("saving a question") { try runtime.database.createChatRequest(ChatRequest(
                projectId: question.projectId, runId: question.runId, agentId: question.agentId, kind: .question,
                title: "\(question.agentName) asks", body: question.body, questions: question.questions.isEmpty ? nil : question.questions, createdAt: .now
            )) }
        }
    }

    func spawner(of agent: Agent) throws -> Agent? {
        guard let spawnerID = agent.spawnedById else { return nil }
        return try runtime.database.agent(id: spawnerID)
    }

    func reportToSpawner(_ session: AgentSession) {
        let agent = session.agent
        guard agent.spawnedById != nil, agent.runId == nil, let agentID = agent.id else { return }
        let failed = agent.status == .failed
        guard failed || (try? hasOpenQuestion(session)) == false else { return }
        let submitted = results.removeValue(forKey: agentID)
        let name = displayName(of: agent)
        let report = failed
            ? "\(name) failed: \(agent.lastError ?? "unknown error")"
            : submitted ?? currentTurnReply(session).nilIfEmpty ?? "\(name) ended its turn without a reply."
        if let spawner = try? spawner(of: agent), let spawnerSession = runtime.session(for: spawner) {
            spawnerSession.send("Report from \(name):\n\n\(report)")
            return
        }
        logged("saving a report") { try runtime.database.createChatRequest(ChatRequest(
            projectId: agent.projectId, agentId: agentID, kind: .notice,
            title: "Report from \(name)", body: report, createdAt: .now
        )) }
    }

    func currentTurnReply(_ session: AgentSession) -> String {
        for entry in session.transcript.entries.reversed() {
            switch entry.content {
            case .assistant(let text): return text
            case .user: return ""
            default: continue
            }
        }
        return ""
    }

    func endRelay(for run: Run) {
        guard let runId = run.id else { return }
        questionRelay.flush(runId: runId)
        let agents = (try? runtime.database.agents(inProject: run.projectId).filter { $0.runId == runId }.compactMap(\.id)) ?? []
        awaitingOwner.subtract(agents)
    }

    func ownsChat(_ agent: Agent) throws -> Bool {
        agent.ownsChat
    }

    func requireChatOwner(_ agent: Agent) throws {
        guard try ownsChat(agent) else { throw HandoffError.notAllowed("Only a Commander or Pilot can manage agents.") }
    }

    func displayName(of agent: Agent) -> String {
        runtime.database.displayName(of: agent)
    }

    func otherAgent(named name: String, from agent: Agent) throws -> Agent {
        let candidates = try runtime.database.agents(inProject: agent.projectId).filter { $0.id != agent.id && $0.archivedAt == nil && !$0.isHidden }
        return try resolveAgent(named: name, among: candidates, config: try projectConfig(for: agent), missing: "No other agent named “\(name)” in this project.")
    }

    func resolveAgent(named name: String, among candidates: [Agent], config: ProjectConfig, missing: String) throws -> Agent {
        let requested = name.trimmingCharacters(in: .whitespaces)
        if let exact = candidates.first(where: { $0.name.caseInsensitiveCompare(requested) == .orderedSame }) {
            return exact
        }
        let matches = candidates.filter { AgentNaming.displayName(of: $0, config: config).caseInsensitiveCompare(requested) == .orderedSame }
        if matches.count == 1, let match = matches.first { return match }
        if let first = matches.first {
            throw HandoffError.notAllowed("Several agents are called “\(AgentNaming.displayName(of: first, config: config))”: \(matches.map(\.name).joined(separator: ", ")). Use one of those exact names.")
        }
        throw HandoffError.notAllowed("\(missing) Agents: \(distinctNames(of: candidates, config: config).joined(separator: ", ")).")
    }

    func distinctNames(of agents: [Agent], config: ProjectConfig) -> [String] {
        let names = agents.map { AgentNaming.displayName(of: $0, config: config) }
        let counts = Dictionary(names.map { ($0.lowercased(), 1) }, uniquingKeysWith: +)
        return zip(agents, names).map { agent, name in
            counts[name.lowercased(), default: 0] > 1 && name != agent.name ? "\(name) (\(agent.name))" : name
        }
    }

    func listing(of agent: Agent, label: String, isCaller: Bool) -> String {
        var fields = ["\(agent.kind?.rawValue ?? agent.role)", "status \(agent.status.rawValue)"]
        if !agent.skills.isEmpty { fields.append("skills \(agent.skills.joined(separator: ", "))") }
        if let branch = agent.branch { fields.append("branch \(branch)") }
        fields.append(agent.worktreePath.map { "worktree \($0)" } ?? "read-only")
        if agent.runId != nil { fields.append("in a run") }
        if !agent.task.isEmpty { fields.append("task: \(agent.task)") }
        return "- \(label)\(isCaller ? " (you)" : ""): " + fields.joined(separator: "; ")
    }
}
