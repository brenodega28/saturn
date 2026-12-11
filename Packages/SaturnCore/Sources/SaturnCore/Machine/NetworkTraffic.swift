import Darwin
import Foundation

struct NetworkTraffic: Sendable, Hashable {
    struct Counters: Sendable, Hashable {
        var inBytes: UInt64
        var outBytes: UInt64

        var total: UInt64 { inBytes &+ outBytes }
    }

    var at: Date
    var interfaces: [String: Counters]

    var primary: String? {
        interfaces.max { $0.value.total < $1.value.total }?.key
    }

    func rate(since previous: NetworkTraffic?) -> MachineNetwork {
        guard let name = primary else { return MachineNetwork(interface: "") }
        guard let previous, let before = previous.interfaces[name], let now = interfaces[name] else { return MachineNetwork(interface: name) }
        let seconds = at.timeIntervalSince(previous.at)
        guard seconds > 0 else { return MachineNetwork(interface: name) }
        func perSecond(_ after: UInt64, _ before: UInt64) -> Double {
            after >= before ? Double(after - before) / seconds : 0
        }
        return MachineNetwork(interface: name, inBytesPerSec: perSecond(now.inBytes, before.inBytes), outBytesPerSec: perSecond(now.outBytes, before.outBytes))
    }

    static func read(at date: Date) -> NetworkTraffic? {
        var mib: [Int32] = [CTL_NET, PF_ROUTE, 0, 0, NET_RT_IFLIST2, 0]
        var length = 0
        guard sysctl(&mib, 6, nil, &length, nil, 0) == 0, length > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: length)
        guard sysctl(&mib, 6, &buffer, &length, nil, 0) == 0 else { return nil }
        var interfaces: [String: Counters] = [:]
        buffer.withUnsafeBytes { raw in
            var offset = 0
            while offset + MemoryLayout<if_msghdr>.size <= length {
                let header = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr.self)
                guard header.ifm_msglen > 0 else { break }
                if Int32(header.ifm_type) == RTM_IFINFO2, offset + MemoryLayout<if_msghdr2>.size <= length {
                    let message = raw.loadUnaligned(fromByteOffset: offset, as: if_msghdr2.self)
                    if let name = interfaceName(index: message.ifm_index), isPhysical(name) {
                        interfaces[name] = Counters(inBytes: message.ifm_data.ifi_ibytes, outBytes: message.ifm_data.ifi_obytes)
                    }
                }
                offset += Int(header.ifm_msglen)
            }
        }
        return NetworkTraffic(at: date, interfaces: interfaces)
    }

    static func isPhysical(_ name: String) -> Bool {
        name.hasPrefix("en") || name.hasPrefix("eth")
    }

    private static func interfaceName(index: UInt16) -> String? {
        var name = [CChar](repeating: 0, count: Int(IF_NAMESIZE) + 1)
        guard if_indextoname(UInt32(index), &name) != nil else { return nil }
        return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }
}
