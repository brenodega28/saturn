public enum ProjectSync: Equatable, Sendable {
    case connecting
    case copying(Double?)

    public init?(state: DaemonConnectionState, progress: Double?, isReplicaBehind: Bool) {
        switch state {
        case .connecting, .disconnected: self = .connecting
        case .syncing: self = .copying(progress)
        case .connected where !isReplicaBehind: self = .copying(progress)
        case .connected, .idle, .refused: return nil
        }
    }

    public var status: String {
        switch self {
        case .connecting: "Connecting to Orbit…"
        case .copying(nil): "Syncing your projects…"
        case .copying(let progress?): "Syncing your projects… \(Int(progress * 100))%"
        }
    }
}
