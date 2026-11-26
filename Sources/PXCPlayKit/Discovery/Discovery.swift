internal import CChiaki
import Foundation

public struct ConsoleHost: Sendable, Hashable {
    public enum State: String, Sendable { case ready, standby, unknown }

    public let state: State
    public let address: String
    public let name: String
    public let id: String
    public let type: String
    public let systemVersion: String
    public let runningApp: String?
    public let isPS5: Bool

    init(_ h: UnsafeMutablePointer<ChiakiDiscoveryHost>) {
        func s(_ p: UnsafePointer<CChar>?) -> String? { p.map { String(cString: $0) } }
        let c = h.pointee
        switch c.state {
        case CHIAKI_DISCOVERY_HOST_STATE_READY: state = .ready
        case CHIAKI_DISCOVERY_HOST_STATE_STANDBY: state = .standby
        default: state = .unknown
        }
        address = s(c.host_addr) ?? "?"
        name = s(c.host_name) ?? "?"
        id = s(c.host_id) ?? "?"
        type = s(c.host_type) ?? "?"
        systemVersion = s(c.system_version) ?? "?"
        runningApp = s(c.running_app_name)
        isPS5 = chiaki_discovery_host_is_ps5(h)
    }
}

/// Broadcasts discovery pings on the LAN and reports the current host list on every change.
public final class Discovery: @unchecked Sendable {
    private let logger = ChiakiLogger()
    private let service = UnsafeMutablePointer<ChiakiDiscoveryService>.allocate(capacity: 1)
    private let onUpdate: @Sendable ([ConsoleHost]) -> Void

    public init(onUpdate: @escaping @Sendable ([ConsoleHost]) -> Void) throws {
        ensureChiakiInit()
        self.onUpdate = onUpdate

        var addr = sockaddr_in()
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_addr.s_addr = 0xffff_ffff // 255.255.255.255
        var storage = sockaddr_storage()
        withUnsafeBytes(of: &addr) { src in
            withUnsafeMutableBytes(of: &storage) { $0.copyMemory(from: src) }
        }

        var opts = ChiakiDiscoveryServiceOptions()
        opts.ping_ms = 500
        opts.hosts_max = 16
        opts.host_drop_pings = 3
        opts.send_addr_size = MemoryLayout<sockaddr_in>.size
        opts.cb = { hosts, count, user in
            let me = Unmanaged<Discovery>.fromOpaque(user!).takeUnretainedValue()
            me.onUpdate((0..<count).map { ConsoleHost(hosts! + $0) })
        }
        opts.cb_user = Unmanaged.passUnretained(self).toOpaque()

        // macOS often refuses 255.255.255.255 (EHOSTUNREACH); libchiaki then also pings these per-subnet broadcasts
        var broadcasts = Self.subnetBroadcasts()
        opts.broadcast_num = broadcasts.count

        // init copies both buffers, so they only have to live through this call
        let err = withUnsafeMutablePointer(to: &storage) { p in
            broadcasts.withUnsafeMutableBufferPointer { b in
                opts.send_addr = p
                opts.broadcast_addrs = b.baseAddress
                return chiaki_discovery_service_init(service, &opts, logger.ptr)
            }
        }
        if err != CHIAKI_ERR_SUCCESS {
            service.deallocate()
            throw ChiakiError(code: err)
        }
    }

    deinit {
        chiaki_discovery_service_fini(service)
        service.deallocate()
    }

    /// IPv4 broadcast address of every active interface (e.g. 192.168.1.255).
    static func subnetBroadcasts() -> [sockaddr_storage] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return [] }
        defer { freeifaddrs(list) }
        var result: [sockaddr_storage] = []
        var seen = Set<UInt32>()
        for ifa in sequence(first: list, next: { $0?.pointee.ifa_next }).compactMap({ $0?.pointee }) {
            let flags = Int32(ifa.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_BROADCAST != 0, flags & IFF_LOOPBACK == 0,
                  let a = ifa.ifa_addr, a.pointee.sa_family == sa_family_t(AF_INET),
                  let b = ifa.ifa_dstaddr // on BSD this holds the broadcast address when IFF_BROADCAST
            else { continue }
            var s = sockaddr_storage()
            withUnsafeMutableBytes(of: &s) { $0.copyMemory(from: UnsafeRawBufferPointer(start: b, count: MemoryLayout<sockaddr_in>.size)) }
            let ip = withUnsafeBytes(of: &s) { $0.load(as: sockaddr_in.self).sin_addr.s_addr }
            if seen.insert(ip).inserted { result.append(s) }
        }
        return result
    }

    /// Wakes a console from rest mode. `registKey` is the key obtained at registration (hex string, max 8 chars).
    public static func wake(host: String, registKey: String, ps5: Bool = true) throws {
        ensureChiakiInit()
        guard registKey.count <= 8, let credential = UInt64(registKey, radix: 16) else {
            throw ChiakiError(code: CHIAKI_ERR_INVALID_DATA)
        }
        let logger = ChiakiLogger()
        try ChiakiError.check(chiaki_discovery_wakeup(logger.ptr, nil, host, credential, ps5))
    }
}
