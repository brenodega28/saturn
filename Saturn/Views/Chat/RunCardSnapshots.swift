import AppKit
import SaturnCore

struct RunSnapshotKey: Hashable {
    let projectID: Int64
    let name: String
    let startedAt: Date?
    let port: Int

    init?(_ instance: AppInstance) {
        guard instance.state == .running, let port = instance.ports.first else { return nil }
        projectID = instance.projectId
        name = instance.name
        startedAt = instance.startedAt
        self.port = port
    }
}

enum RunSnapshotSchedule {
    static let firstDelay: TimeInterval = 3
    static let retryDelay: TimeInterval = 10
    static let interval: TimeInterval = 60
    static let hiddenDelay: TimeInterval = 2

    static func wait(runningSince: Date, lastAttempt: Date?, hasImage: Bool, now: Date) -> TimeInterval {
        let due = lastAttempt?.addingTimeInterval(hasImage ? interval : retryDelay)
            ?? runningSince.addingTimeInterval(firstDelay)
        return max(0, due.timeIntervalSince(now))
    }
}

@MainActor
@Observable
final class RunSnapshotStore {
    static let shared = RunSnapshotStore()

    private var images: [RunSnapshotKey: NSImage] = [:]
    @ObservationIgnored private var attempts: [RunSnapshotKey: Date] = [:]
    @ObservationIgnored private var runningSince: [RunSnapshotKey: Date] = [:]
    @ObservationIgnored private let capture: (URL) async -> NSImage?
    @ObservationIgnored private let isVisible: () -> Bool

    init(
        capture: @escaping (URL) async -> NSImage? = { await RunCardCapture.image(of: $0) },
        isVisible: @escaping () -> Bool = { NSApp.occlusionState.contains(.visible) }
    ) {
        self.capture = capture
        self.isVisible = isVisible
    }

    func image(for key: RunSnapshotKey) -> NSImage? {
        images[key]
    }

    @discardableResult
    func firstSeenRunning(_ key: RunSnapshotKey, now: Date = .now) -> Date {
        if let seen = runningSince[key] { return seen }
        runningSince[key] = now
        return now
    }

    func prune(projectID: Int64, keeping instances: [AppInstance], now: Date = .now) {
        let current = Set(instances.compactMap(RunSnapshotKey.init))
        for key in current { firstSeenRunning(key, now: now) }
        let isStale = { (key: RunSnapshotKey) in key.projectID == projectID && !current.contains(key) }
        for key in images.keys.filter(isStale) { images[key] = nil }
        for key in attempts.keys.filter(isStale) { attempts[key] = nil }
        for key in runningSince.keys.filter(isStale) { runningSince[key] = nil }
    }

    func refresh(_ key: RunSnapshotKey) async {
        guard let url = RunCardText.url(port: key.port) else { return }
        let previous = attempts[key]
        attempts[key] = .now
        let image = await capture(url)
        guard !Task.isCancelled else {
            attempts[key] = previous
            return
        }
        if let image { images[key] = image }
    }

    func keepCurrent(_ key: RunSnapshotKey) async {
        while !Task.isCancelled {
            let wait = RunSnapshotSchedule.wait(runningSince: firstSeenRunning(key),lastAttempt: attempts[key], hasImage: images[key] != nil, now: .now)
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            if isVisible() {
                await refresh(key)
            } else {
                try? await Task.sleep(for: .seconds(RunSnapshotSchedule.hiddenDelay))
            }
        }
    }
}
