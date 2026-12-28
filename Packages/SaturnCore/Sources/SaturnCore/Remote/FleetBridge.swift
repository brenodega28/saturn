import Foundation
import GRDB

public struct FleetUnreachable: Error, LocalizedError, Equatable {
    public var host: String
    public var daemon: DaemonID?

    public init(host: String, daemon: DaemonID? = nil) {
        self.host = host
        self.daemon = daemon
    }

    public init(daemon: DaemonID, name: String? = nil) {
        self.init(host: name ?? daemon.uuidString.lowercased(), daemon: daemon)
    }

    public var errorDescription: String? { "\(host) is unreachable — reconnect it and approve again." }

    public var failure: CommandFailure { CommandFailure(code: .unreachable, message: "\(host) is unreachable. Check that Saturn is running there and linked to this Mac.") }
}

@MainActor
final class FleetLink {
    let destination: String
    let client: DaemonClient
    var observation: AnyDatabaseCancellable?
    var observedReplica: ObjectIdentifier?

    init(destination: String, client: DaemonClient) {
        self.destination = destination
        self.client = client
    }

    var hostName: String { SSHDestination.displayName(destination) }

    var status: FleetHostStatus {
        let state: FleetHostStatus.State
        var error: String?
        switch client.state {
        case .connected: state = .connected
        case .idle, .connecting, .syncing: state = .connecting
        case .disconnected(let message), .refused(let message, _):
            state = .disconnected
            error = message
        }
        return FleetHostStatus(destination: destination, name: client.identity?.name, daemon: client.identity?.id, state: state, error: error)
    }
}

@MainActor
public final class FleetBridge {
    public typealias Transport = @Sendable (String) -> DaemonTransport

    let database: AppDatabase
    let clientID: UUID
    let replicasDirectory: URL
    var transport: Transport
    var backoff: [Duration]?
    private(set) var links: [String: FleetLink] = [:]
    var onConnected: (@MainActor (String) -> Void)?
    var onReplicaChanged: (@MainActor (String) -> Void)?
    var peer: DaemonIdentity?
    var onCommand: (@MainActor (CommandEnvelope) async -> ResultEnvelope)?

    init(database: AppDatabase, clientID: UUID, replicasDirectory: URL, transport: Transport? = nil) {
        self.database = database
        self.clientID = clientID
        self.replicasDirectory = replicasDirectory
        self.transport = transport ?? { RemoteDaemonInstaller.transport(destination: $0) }
    }

    func start() {
        for host in (try? database.fleetHosts()) ?? [] { connect(host) }
    }

    func stop() {
        links.values.forEach { $0.client.stop() }
        links = [:]
    }

    @discardableResult
    func register(_ input: String) throws -> FleetHost {
        let destination = try SSHDestination.normalize(input)
        let host = try database.registerFleetHost(destination)
        connect(host)
        return host
    }

    func unregister(_ input: String) throws {
        let destination = (try? SSHDestination.normalize(input)) ?? input
        links.removeValue(forKey: destination)?.client.stop()
        try database.unregisterFleetHost(destination)
    }

    var statuses: [FleetHostStatus] {
        ((try? database.fleetHosts()) ?? []).map { host in
            links[host.destination]?.status ?? FleetHostStatus(
                destination: host.destination, name: host.name, daemon: host.daemonId.flatMap(DaemonID.init(uuidString:)), state: .disconnected
            )
        }
    }

    func link(destination: String) -> FleetLink? { links[destination] }

    func link(daemon: DaemonID) -> FleetLink? {
        if let live = links.values.first(where: { $0.client.identity?.id == daemon }) { return live }
        let known = ((try? database.fleetHosts()) ?? []).first { $0.daemonId.flatMap(DaemonID.init(uuidString:)) == daemon }
        return known.flatMap { links[$0.destination] }
    }

    var connectedIdentities: [DaemonIdentity] {
        links.values.filter { $0.client.state.isConnected }.compactMap(\.client.identity)
    }

    func connectedClient(daemon: DaemonID) -> DaemonClient? {
        links.values.first { $0.client.state.isConnected && $0.client.identity?.id == daemon }?.client
    }

    func connectedClient(destination: String) throws -> DaemonClient {
        guard let link = links[destination], link.client.state.isConnected else {
            throw FleetUnreachable(host: SSHDestination.displayName(destination))
        }
        return link.client
    }

    func send<C: DaemonCommand>(_ command: C, to destination: String) async throws -> C.Response {
        let client = try connectedClient(destination: destination)
        do {
            return try await client.send(command)
        } catch is ChannelError {
            throw FleetUnreachable(host: SSHDestination.displayName(destination))
        }
    }

    private func connect(_ host: FleetHost) {
        guard links[host.destination] == nil else { return }
        let known = host.daemonId.flatMap(DaemonID.init(uuidString:)).map { DaemonIdentity(id: $0, name: host.name ?? host.displayName) }
        let client = DaemonClient(clientID: clientID, transport: transport(host.destination), replicasDirectory: replicasDirectory, knownDaemon: known)
        if let backoff { client.backoff = backoff }
        client.peer = peer
        client.onCommand = { [weak self, weak client] envelope in
            guard let onCommand = self?.onCommand, let caller = client?.identity?.id else {
                return ResultEnvelope(id: envelope.id, ok: nil, error: CommandFailure(code: .forbidden, message: "This daemon doesn’t accept fleet commands."))
            }
            return await CommandCaller.$clientID.withValue(caller) { await onCommand(envelope) }
        }
        let link = FleetLink(destination: host.destination, client: client)
        client.onReplicaReady = { [weak self, weak link] replica in
            guard let self, let link else { return }
            self.connected(link, replica: replica)
        }
        links[host.destination] = link
        client.start()
    }

    private func connected(_ link: FleetLink, replica: ReplicaDatabase) {
        if let identity = link.client.identity {
            try? database.recordFleetIdentity(identity, destination: link.destination)
        }
        if link.observedReplica != ObjectIdentifier(replica) {
            link.observedReplica = ObjectIdentifier(replica)
            let destination = link.destination
            link.observation = DatabaseRegionObservation(tracking: Table("task"), Table("run"), Table("chatRequest"), Table("permissionRequest")).start(
                in: replica.database.writer,
                onError: { _ in },
                onChange: { [weak self] _ in Task { @MainActor in self?.onReplicaChanged?(destination) } }
            )
        }
        onConnected?(link.destination)
    }
}
