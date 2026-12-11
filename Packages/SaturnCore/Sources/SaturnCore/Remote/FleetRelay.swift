import Foundation
import Hummingbird
import HummingbirdWebSocket

struct FleetRelayTarget: Sendable {
    var destination: String
    var transport: DaemonTransport

    var hostName: String { SSHDestination.displayName(destination) }
}

typealias FleetRelayResolver = @MainActor @Sendable (String) -> FleetRelayTarget?

extension FleetBridge {
    func relayTarget(daemonID: String) -> FleetRelayTarget? {
        guard let daemon = DaemonID(uuidString: daemonID),
              let status = statuses.first(where: { $0.daemon == daemon }) else { return nil }
        return FleetRelayTarget(destination: status.destination, transport: transport(status.destination))
    }
}

extension RemoteAccessGateway {
    func relay(daemonID: String, inbound: WebSocketInboundStream, outbound: WebSocketOutboundWriter, request: Request) async {
        guard let token = Self.token(in: request), let device = devices.authenticate(token) else {
            try? await outbound.close(.unknown(RemoteAccessServer.unauthorizedCloseCode), reason: "Unauthorized")
            return
        }
        guard let target = await fleetTarget(daemonID) else {
            try? await outbound.close(.unknown(RemoteAccessServer.unknownMachineCloseCode), reason: "Unknown machine")
            return
        }
        let unreachable = "\(target.hostName) is unreachable"
        guard let (channel, _) = try? target.transport.open() else {
            try? await outbound.close(.unknown(RemoteAccessServer.unreachableCloseCode), reason: unreachable)
            return
        }
        let link = bridges.add(device: device.id, channel: channel)
        defer { bridges.remove(link) }
        let pump = Task {
            for await line in channel.lines {
                do {
                    try await outbound.write(.text(String(decoding: line, as: UTF8.self)))
                } catch {
                    break
                }
            }
            channel.close()
            switch link.ending {
            case .revoked:
                try? await outbound.close(.unknown(RemoteAccessServer.unauthorizedCloseCode), reason: "Revoked")
            case .shutdown, .browserLeft:
                try? await outbound.close(.normalClosure, reason: nil)
            case nil:
                try? await outbound.close(.unknown(RemoteAccessServer.unreachableCloseCode), reason: unreachable)
            }
        }
        do {
            for try await message in inbound.messages(maxSize: Self.maximumMessageSize) {
                guard case .text(let text) = message else { continue }
                try channel.sendRaw(Self.line(text))
            }
        } catch {}
        if !channel.isClosed { link.end(.browserLeft) }
        channel.close()
        await pump.value
    }
}
