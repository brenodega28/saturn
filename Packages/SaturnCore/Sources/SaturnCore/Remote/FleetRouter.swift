import Foundation

@MainActor
public final class FleetRouter: FleetRouting {
    private unowned let host: SaturnHost

    init(host: SaturnHost) {
        self.host = host
    }

    public func send<C: DaemonCommand>(_ command: C, to daemon: DaemonID) async throws -> C.Response {
        let result = try await deliver(try CommandCoding.envelope(command), to: daemon)
        return try CommandCoding.response(of: C.self, from: result)
    }

    public func isReachable(_ daemon: DaemonID) -> Bool {
        daemon == host.identity.id || directPeers.contains { $0.id == daemon } || relayedPeers.contains(daemon)
    }

    var directPeers: [DaemonIdentity] {
        var seen = Set<DaemonID>()
        return (host.fleet.connectedIdentities + (host.server?.peers ?? [])).filter { $0.id != host.identity.id && seen.insert($0.id).inserted }
    }

    var relayedPeers: Set<DaemonID> {
        Set(knownRoutes.values.joined())
    }

    private var knownRoutes: [DaemonID: Set<DaemonID>] = [:]

    func name(of daemon: DaemonID) -> String? {
        if daemon == host.identity.id { return host.identity.name }
        if let peer = directPeers.first(where: { $0.id == daemon }) { return peer.name }
        return ((try? host.database.fleetHosts()) ?? []).first { $0.daemonId.flatMap(DaemonID.init(uuidString:)) == daemon }?.name
    }

    func deliver(_ envelope: CommandEnvelope, to daemon: DaemonID) async throws -> ResultEnvelope {
        if daemon == host.identity.id {
            return await CommandCaller.$clientID.withValue(host.identity.id) { await host.handle(envelope) }
        }
        if let result = try await deliverDirectly(envelope, to: daemon) { return result }
        let relay = FleetCommands.Relay(target: daemon, command: envelope.name, args: try JSONValue.decoding(envelope.args))
        let relayEnvelope = try CommandCoding.envelope(relay)
        for peer in directPeers where peer.id != daemon {
            guard let result = try await deliverDirectly(relayEnvelope, to: peer.id) else { continue }
            let relayed: RelayedResult
            do {
                relayed = try CommandCoding.response(of: FleetCommands.Relay.self, from: result)
            } catch let failure as CommandFailure where failure.code == .unreachable || failure.code == .unknownCommand {
                knownRoutes[peer.id, default: []].remove(daemon)
                continue
            }
            knownRoutes[peer.id, default: []].insert(daemon)
            return ResultEnvelope(id: envelope.id, ok: try relayed.ok.map { try CommandCoding.encoder.encode($0) }, error: relayed.error)
        }
        throw FleetUnreachable(daemon: daemon, name: name(of: daemon))
    }

    func deliverDirectly(_ envelope: CommandEnvelope, to daemon: DaemonID) async throws -> ResultEnvelope? {
        do {
            if let client = host.fleet.connectedClient(daemon: daemon) {
                return try await client.send(envelope: envelope)
            }
            if let session = host.server?.peerSession(daemon: daemon) {
                return try await session.send(envelope: envelope)
            }
        } catch is ChannelError {
            return nil
        }
        return nil
    }

    func handleRelay(_ relay: FleetCommands.Relay) async throws -> RelayedResult {
        let caller = CommandCaller.clientID
        let envelope = CommandEnvelope(name: relay.command, args: try CommandCoding.encoder.encode(relay.args))
        let result: ResultEnvelope
        if relay.target == host.identity.id {
            let callerIsPeer = caller.map { id in directPeers.contains { $0.id == id } } ?? false
            let origin = callerIsPeer ? (relay.origin ?? caller) : caller
            result = await CommandCaller.$clientID.withValue(origin) { await host.handle(envelope) }
        } else {
            var forwarded = relay
            forwarded.origin = caller
            guard relay.command != FleetCommands.Relay.name,
                  let direct = try await deliverDirectly(try CommandCoding.envelope(forwarded), to: relay.target) else {
                throw FleetUnreachable(daemon: relay.target, name: name(of: relay.target)).failure
            }
            return try CommandCoding.response(of: FleetCommands.Relay.self, from: direct)
        }
        return RelayedResult(ok: try result.ok.map { try JSONValue.decoding($0) }, error: result.error)
    }
}

extension JSONValue {
    static func decoding(_ data: Data) throws -> JSONValue {
        try CommandCoding.decoder.decode(JSONValue.self, from: data)
    }
}
