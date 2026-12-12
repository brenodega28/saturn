import SaturnCore
import SwiftUI

@MainActor
private let viewReadMemo = ViewReadMemo()

@MainActor
private final class ViewReadMemo {
    private var entries: [AnyHashable: (stamp: AnyHashable, value: Any)] = [:]

    func value<Value>(_ key: AnyHashable, stamp: AnyHashable, build: () -> Value) -> Value {
        if let entry = entries[key], entry.stamp == stamp, let value = entry.value as? Value { return value }
        let value = build()
        entries[key] = (stamp, value)
        return value
    }
}

extension DaemonWorkspace {
    /// A database read for view bodies: rebuilt only when the replica or chat revision (or `extra`) changes.
    func memoRead<Value>(_ key: AnyHashable, extra: AnyHashable = 0, build: () -> Value) -> Value {
        let scoped = [ObjectIdentifier(self) as AnyHashable, key]
        return viewReadMemo.value(scoped, stamp: [connection.revision, chatRevision, extra] as [AnyHashable], build: build)
    }

    func chat(withID id: Int64) -> Chat? {
        memoRead("chat-\(id)") { try? database.task(id: id) }
    }

    func chatRuns(_ id: Int64) -> [Run] {
        memoRead("runs-\(id)") { (try? database.runs(taskId: id)) ?? [] }
    }

    func projectRuns(_ id: Int64) -> [Run] {
        memoRead("project-runs-\(id)") { (try? database.runs(projectId: id)) ?? [] }
    }
}
