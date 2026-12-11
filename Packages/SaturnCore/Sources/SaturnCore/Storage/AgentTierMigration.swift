import Foundation
import GRDB

enum AgentTierMigration {
    static let identifier = "v37-agent-tiers"
    static let legacyRoles = ["lead", "global-lead"]

    static func migrate(_ db: Database) throws {
        try renameMessageTable(db)
        try renameChatModelColumns(db)
        try rewriteAgents(db)
        try rewriteMessageTitles(db)
        try rewriteChatTitles(db)
        try rewriteStoredIDs(db)
        if try db.tableExists(ChangeLog.tableName) {
            try db.execute(sql: "DELETE FROM changeLog")
        }
    }

    static func renameMessageTable(_ db: Database) throws {
        guard try db.tableExists("leadMessage"), try !db.tableExists("chatMessage") else { return }
        try db.execute(sql: "ALTER TABLE leadMessage RENAME TO chatMessage")
        try db.execute(sql: "DROP INDEX IF EXISTS leadMessage_on_projectId")
        try db.execute(sql: "DROP INDEX IF EXISTS leadMessage_on_taskId")
        try db.create(index: "chatMessage_on_projectId", on: "chatMessage", columns: ["projectId"], ifNotExists: true)
        try db.create(index: "chatMessage_on_taskId", on: "chatMessage", columns: ["taskId"], ifNotExists: true)
    }

    static func renameChatModelColumns(_ db: Database) throws {
        let columns = Set(try db.columns(in: "task").map(\.name))
        if columns.contains("leadModel"), !columns.contains("chatModel") {
            try db.execute(sql: "ALTER TABLE task RENAME COLUMN leadModel TO chatModel")
        }
        if columns.contains("leadEffort"), !columns.contains("chatEffort") {
            try db.execute(sql: "ALTER TABLE task RENAME COLUMN leadEffort TO chatEffort")
        }
    }

    static func rewriteAgents(_ db: Database) throws {
        let rows = try Row.fetchAll(db, sql: """
            SELECT agent.id, agent.projectId, agent.role, agent.name, task.kind AS chatKind, project.kind AS projectKind
            FROM agent
            JOIN project ON project.id = agent.projectId
            LEFT JOIN task ON task.id = agent.taskId
            WHERE agent.role IN ('lead', 'global-lead')
            ORDER BY agent.id
            """)
        var taken: [Int64: Set<String>] = [:]
        for row in rows {
            let projectId: Int64 = row["projectId"]
            if taken[projectId] == nil {
                taken[projectId] = Set(try String.fetchAll(db, sql: "SELECT lower(name) FROM agent WHERE projectId = ?", arguments: [projectId]))
            }
            let kind = tier(role: row["role"], chatKind: row["chatKind"], projectKind: row["projectKind"])
            let oldName: String = row["name"]
            let name = renamed(oldName, to: kind, taken: taken[projectId] ?? [])
            taken[projectId]?.insert(name.lowercased())
            try db.execute(sql: "UPDATE agent SET role = ?, name = ? WHERE id = ?", arguments: [kind.rawValue, name, row["id"] as Int64])
            if name != oldName {
                try db.execute(sql: "UPDATE chatMessage SET title = ? WHERE title = ? AND projectId = ?", arguments: [name, oldName, projectId])
            }
        }
    }

    static func rewriteMessageTitles(_ db: Database) throws {
        let rows = try Row.fetchAll(db, sql: """
            SELECT chatMessage.id, chatMessage.title, task.kind AS chatKind, project.kind AS projectKind
            FROM chatMessage
            JOIN task ON task.id = chatMessage.taskId
            JOIN project ON project.id = task.projectId
            WHERE chatMessage.title = 'Lead' OR chatMessage.title LIKE 'Lead %'
            """)
        for row in rows {
            let title: String = row["title"]
            let renamed = renamed(title, to: tier(role: "lead", chatKind: row["chatKind"], projectKind: row["projectKind"]), taken: [])
            guard renamed != title else { continue }
            try db.execute(sql: "UPDATE chatMessage SET title = ? WHERE id = ?", arguments: [renamed, row["id"] as Int64])
        }
    }

    static func tier(role: String, chatKind: String?, projectKind: String?) -> AgentKind {
        if role == "global-lead" || projectKind == ProjectKind.global.rawValue { return .general }
        return chatKind == RequestKind.chat.rawValue ? .commander : .pilot
    }

    static func renamed(_ name: String, to kind: AgentKind, taken: Set<String>) -> String {
        guard let number = AgentNaming.number(of: name, base: "Lead") else { return name }
        let wanted = name.caseInsensitiveCompare("Lead") == .orderedSame ? kind.name : "\(kind.name) \(number)"
        guard taken.contains(wanted.lowercased()) else { return wanted }
        var next = number + 1
        while taken.contains("\(kind.name) \(next)".lowercased()) { next += 1 }
        return "\(kind.name) \(next)"
    }

    static func rewriteChatTitles(_ db: Database) throws {
        try db.execute(sql: """
            UPDATE task SET title = CASE
                WHEN (SELECT kind FROM project WHERE project.id = task.projectId) = 'global' THEN 'General'
                ELSE 'Commander' END
            WHERE kind = 'chat' AND title = 'Lead'
            """)
    }

    static func rewriteStoredIDs(_ db: Database) throws {
        try db.execute(sql: "UPDATE chatMessage SET kind = 'agent' WHERE kind = 'lead'")
        try db.execute(sql: """
            UPDATE run SET engineState = json_set(engineState, '$.hold.handledBy', 'pilot')
            WHERE json_valid(engineState) AND json_extract(engineState, '$.hold.handledBy') = 'lead'
            """)
        try db.execute(sql: """
            UPDATE run SET engineState = json_remove(
                json_set(engineState, '$.pilotAttempts', json_extract(engineState, '$.leadAttempts')), '$.leadAttempts')
            WHERE json_valid(engineState) AND json_type(engineState, '$.leadAttempts') IS NOT NULL
            """)
        let snapshots = try Row.fetchAll(db, sql: "SELECT id, workflowSnapshot FROM run WHERE workflowSnapshot LIKE '%agent: lead%'")
        for row in snapshots {
            let yaml: String = row["workflowSnapshot"]
            let rewritten = WorkflowYAMLRewrite.pilotSteps(in: yaml)
            try db.execute(sql: "UPDATE run SET workflowSnapshot = ? WHERE id = ?", arguments: [rewritten, row["id"] as Int64])
        }
        try db.execute(sql: """
            UPDATE runStep SET input = replace(input, '"agent":"lead"', '"agent":"pilot"')
            WHERE input LIKE '%"agent":"lead"%'
            """)
    }
}

enum WorkflowYAMLRewrite {
    static func pilotSteps(in yaml: String) -> String {
        yaml.replacing(/(?m)^(\s*-?\s*agent:\s*)["']?lead["']?\s*$/) { "\($0.output.1)pilot" }
    }
}
