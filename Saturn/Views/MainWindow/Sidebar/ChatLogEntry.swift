import SaturnCore
import SaturnUI
import SwiftUI

struct ChatLogEntry: Identifiable, Hashable {
    enum Kind: Hashable {
        case owner
        case worker
        case tool
    }

    enum Tone: Hashable {
        case need
        case caution
        case stuck
        case build
        case done
        case idle

        var color: Color {
            switch self {
            case .need: Tokens.need
            case .caution: Tokens.caution
            case .stuck: Tokens.stuck
            case .build: Tokens.build
            case .done: Tokens.done
            case .idle: Tokens.idle
            }
        }

        var background: Color {
            switch self {
            case .need: Tokens.needBackground
            case .caution: Tokens.cautionBackground
            case .stuck: Tokens.stuckBackground
            case .build: Tokens.buildBackground
            case .done: Tokens.doneBackground
            case .idle: Tokens.fill
            }
        }

        init(_ status: RunStepStatus) {
            switch status {
            case .running: self = .build
            case .waitingOnYou: self = .need
            case .succeeded: self = .done
            case .failed: self = .stuck
            case .cancelled, .interrupted: self = .idle
            }
        }
    }

    let id: String
    let date: Date
    let who: String
    var agent: Agent?
    let tag: String
    let tone: Tone
    let text: String
    let kind: Kind
    var detail: String?
    var isCheck = false
}

extension DaemonWorkspace {
    func chatLog(for chat: Chat, in project: Project) -> [ChatLogEntry] {
        guard let chatID = chat.id else { return [] }
        return memoRead("chat-log-\(chatID)", extra: app.activityLog.entries.count) { buildChatLog(for: chat, in: project, chatID: chatID) }
    }

    private func buildChatLog(for chat: Chat, in project: Project, chatID: Int64) -> [ChatLogEntry] {
        let owner = ownerSession(for: chat)?.agent
        let ownerName = ownerName(of: chat, in: project)
        var entries = [ChatLogEntry(id: "chat", date: chat.createdAt, who: ownerName, agent: owner, tag: "Started", tone: .idle, text: "Chat opened in \(project.name)", kind: .owner)]
        let runs = chatRuns(chatID)
        var agentsByID: [Int64: Agent] = [:]
        for run in runs {
            guard let runID = run.id else { continue }
            let agents = (try? database.agents(inRun: runID)) ?? []
            for agent in agents { if let id = agent.id { agentsByID[id] = agent } }
            entries.append(ChatLogEntry(id: "run-\(runID)", date: run.startedAt, who: ownerName, agent: owner, tag: "Started", tone: .build, text: "\(run.displayTitle) started", kind: .owner))
            if let ended = run.endedAt {
                entries.append(runEnd(run, at: ended, owner: owner))
            }
            for step in timeline(for: run)?.entries ?? [] {
                entries.append(logEntry(for: step, agent: agents.first { $0.runStepId == step.id }, owner: owner))
            }
        }
        for request in (try? database.chatRequests(taskId: chatID)) ?? [] {
            let agent = request.agentId.flatMap { agentsByID[$0] ?? self.agent(id: $0) }
            let isOpen = request.status == .open
            let tone: ChatLogEntry.Tone = request.kind == .failure ? .stuck : isOpen && Self.needsYouKinds.contains(request.kind) ? .need : .idle
            entries.append(ChatLogEntry(
                id: "request-\(request.id ?? 0)", date: request.createdAt, who: agent.map { displayName(of: $0, in: project) } ?? ownerName,
                agent: agent ?? owner, tag: RequestNotifier.kindTitle(request.kind), tone: tone, text: request.title,
                kind: agent == nil || (agent?.ownsChat == true) ? .owner : .worker, detail: Self.detail(request.body)
            ))
        }
        for worker in chatWorkers(chat, in: project) {
            let agent = worker.agent
            entries.append(ChatLogEntry(
                id: "worker-\(agent.id ?? 0)", date: agent.createdAt, who: displayName(of: agent, in: project), agent: agent,
                tag: "Started", tone: .build, text: "Started on this chat", kind: .worker, detail: agent.branch
            ))
            if let id = agent.id { agentsByID[id] = agent }
        }
        let runIDs = Set(runs.compactMap(\.id))
        for log in app.activityLog.entries where log.level >= .warning && (log.runId.map(runIDs.contains) == true || log.agentId.map { agentsByID[$0] != nil } == true) {
            let agent = log.agentId.flatMap { agentsByID[$0] }
            let lines = log.message.split(separator: "\n", maxSplits: 1)
            entries.append(ChatLogEntry(
                id: "log-\(log.id)", date: log.date, who: agent.map { displayName(of: $0, in: project) } ?? log.source,
                agent: agent ?? owner, tag: log.level == .error ? "Error" : "Warning", tone: log.level == .error ? .stuck : .caution,
                text: lines.first.map(String.init) ?? log.message, kind: .tool, detail: lines.count > 1 ? Self.detail(String(lines[1])) : nil
            ))
        }
        return entries.sorted { ($0.date, $0.id) > ($1.date, $1.id) }
    }

    private static func detail(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return trimmed.count > 600 ? String(trimmed.prefix(600)) + "…" : trimmed
    }

    private func runEnd(_ run: Run, at date: Date, owner: Agent?) -> ChatLogEntry {
        let (tag, tone): (String, ChatLogEntry.Tone) = switch run.status {
        case .succeeded: ("Finished", .done)
        case .failed: ("Failed", .stuck)
        case .cancelled, .interrupted: ("Stopped", .idle)
        default: ("Ended", .idle)
        }
        return ChatLogEntry(
            id: "run-end-\(run.id ?? 0)", date: date, who: owner.map { AgentNaming.displayName(of: $0) } ?? "Pilot", agent: owner, tag: tag, tone: tone,
            text: run.outcome.map(RunTimeline.title(forOutcome:)) ?? run.displayTitle, kind: .owner, detail: run.lastError.flatMap(Self.detail)
        )
    }

    private func logEntry(for step: RunTimeline.Entry, agent: Agent?, owner: Agent?) -> ChatLogEntry {
        let isCheck = step.kind == .checks || step.kind == .gates || step.kind == nil
        let tag = isCheck ? Self.checkTag(step.status) : step.title
        let status = step.outcomeTitle ?? Self.statusTitle(step.status)
        let showsDetail = isCheck && step.status == .failed
        return ChatLogEntry(
            id: "step-\(step.id)", date: step.endedAt ?? step.startedAt, who: agent.map { displayName(of: $0) } ?? "Saturn",
            agent: agent ?? owner, tag: tag, tone: ChatLogEntry.Tone(step.status),
            text: showsDetail ? "\(step.title) · \(status)" : step.summary ?? (isCheck ? "\(step.title) · \(status)" : status),
            kind: Self.kind(of: step, agent: agent), detail: showsDetail ? step.summary.flatMap(Self.detail) : nil, isCheck: isCheck
        )
    }

    static func kind(of step: RunTimeline.Entry, agent: Agent?) -> ChatLogEntry.Kind {
        if (agent?.ownsChat == true) || step.kind == .approve { return .owner }
        if agent != nil || step.kind?.isAgent == true { return .worker }
        return .tool
    }

    private static func checkTag(_ status: RunStepStatus) -> String {
        switch status {
        case .succeeded: "Checks ✓"
        case .failed: "Checks ✕"
        default: "Checks"
        }
    }

    private static func statusTitle(_ status: RunStepStatus) -> String {
        switch status {
        case .running: "Running"
        case .waitingOnYou: "Waiting for you"
        case .succeeded: "Done"
        case .failed: "Failed"
        case .cancelled: "Cancelled"
        case .interrupted: "Interrupted"
        }
    }
}
