import Foundation
import GRDB

enum ChatProviders {
    static func migrate(_ db: Database) throws {
        try db.alter(table: "task") { t in
            t.add(column: "providers", .text).notNull().defaults(to: "[]")
        }
        try db.execute(sql: """
            CREATE TRIGGER task_providers_from_chat_model AFTER INSERT ON task WHEN NEW.chatModel IS NOT NULL
            BEGIN \(append(model: "NEW.chatModel", task: "NEW.id")) END;

            CREATE TRIGGER task_providers_on_chat_model AFTER UPDATE OF chatModel ON task WHEN NEW.chatModel IS NOT NULL
            BEGIN \(append(model: "NEW.chatModel", task: "NEW.id")) END;

            CREATE TRIGGER task_providers_from_agent AFTER INSERT ON agent
            BEGIN \(append(model: "NEW.model", task: agentTask)) END;

            CREATE TRIGGER task_providers_on_agent_model AFTER UPDATE OF model, taskId, runId ON agent
            BEGIN \(append(model: "NEW.model", task: agentTask)) END;

            CREATE TRIGGER task_providers_keep_history AFTER UPDATE OF providers ON task
            WHEN EXISTS (SELECT 1 FROM json_each(OLD.providers) AS old WHERE old.value NOT IN (SELECT value FROM json_each(NEW.providers)))
            BEGIN
                UPDATE task SET providers = (
                    SELECT json_group_array(value) FROM (
                        SELECT value FROM json_each(OLD.providers)
                        UNION ALL
                        SELECT value FROM json_each(NEW.providers) WHERE value NOT IN (SELECT value FROM json_each(OLD.providers))
                    )
                ) WHERE id = NEW.id;
            END;
            """)
        try backfill(db)
    }

    static let agentTask = "COALESCE(NEW.taskId, (SELECT taskId FROM run WHERE id = NEW.runId))"

    static func provider(of model: String) -> String {
        "(CASE WHEN substr(\(model), 1, \(AntigravityModels.idPrefix.count)) = '\(AntigravityModels.idPrefix)' THEN 'antigravity' ELSE 'claude' END)"
    }

    static func append(model: String, task: String) -> String {
        let provider = provider(of: model)
        return """
            UPDATE task SET providers = json_insert(providers, '$[#]', \(provider))
            WHERE id = \(task) AND NOT EXISTS (SELECT 1 FROM json_each(task.providers) WHERE value = \(provider));
            """
    }

    static func backfill(_ db: Database) throws {
        let rows = try Row.fetchAll(db, sql: """
            SELECT taskId, model FROM (
                SELECT id AS taskId, chatModel AS model, 0 AS phase, id AS position FROM task WHERE chatModel IS NOT NULL
                UNION ALL
                SELECT COALESCE(agent.taskId, run.taskId), agent.model, 1, agent.id FROM agent LEFT JOIN run ON run.id = agent.runId
                WHERE COALESCE(agent.taskId, run.taskId) IS NOT NULL
            ) ORDER BY phase, position
            """)
        var providers: [Int64: [String]] = [:]
        for row in rows {
            let taskId: Int64 = row["taskId"]
            let model: String = row["model"]
            let provider = AgentProvider.forModel(model).wireId
            if providers[taskId, default: []].contains(provider) { continue }
            providers[taskId, default: []].append(provider)
        }
        for (taskId, list) in providers {
            let json = String(decoding: try JSONEncoder().encode(list), as: UTF8.self)
            try db.execute(sql: "UPDATE task SET providers = ? WHERE id = ?", arguments: [json, taskId])
        }
    }
}
