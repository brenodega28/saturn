import Foundation
import Observation

/// Memoizes values derived from observable state and the database. An entry is rebuilt only after one of the
/// observable properties its build read changes, or its stamp (the revisions it was built at) differs.
@MainActor
final class DerivedCache {
    private var entries: [AnyHashable: DerivedEntry] = [:]
    private(set) var builds: [AnyHashable: Int] = [:]

    func value<Value>(_ key: AnyHashable, stamp: AnyHashable, build: () -> Value) -> Value {
        let entry = entry(for: key)
        _ = entry.version
        if entry.stamp == stamp, let value = entry.value as? Value { return value }
        builds[key, default: 0] += 1
        let token = entry.beginBuild()
        let value = withObservationTracking(build) { [weak entry] in
            if Thread.isMainThread {
                MainActor.assumeIsolated { entry?.invalidate(token) }
            } else {
                Task { @MainActor in entry?.invalidate(token) }
            }
        }
        entry.value = value
        entry.stamp = stamp
        return value
    }

    private func entry(for key: AnyHashable) -> DerivedEntry {
        if let entry = entries[key] { return entry }
        let entry = DerivedEntry()
        entries[key] = entry
        return entry
    }
}

@MainActor
@Observable
final class DerivedEntry {
    private(set) var version = 0
    @ObservationIgnored var value: Any?
    @ObservationIgnored var stamp: AnyHashable?
    @ObservationIgnored private var token = 0

    func beginBuild() -> Int {
        token += 1
        return token
    }

    func invalidate(_ built: Int) {
        guard built == token else { return }
        value = nil
        stamp = nil
        version += 1
    }
}

enum DerivedKey: Hashable {
    case chatSummaries
    case summaryIndex
    case chatSpend
    case chats(Int64)
    case lastActivity(Int64)
    case mainChat(Int64)
    case archivedChats(Int64)
    case commanderBadge(Int64)
}
