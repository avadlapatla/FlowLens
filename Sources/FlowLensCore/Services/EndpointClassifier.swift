import Darwin
import Foundation

public struct EndpointClassification: Sendable, Equatable, Hashable {
    public let organization: String
    public let region: String
    public let hostname: String?

    public init(organization: String, region: String, hostname: String? = nil) {
        self.organization = organization
        self.region = region
        self.hostname = hostname
    }

    public var displayTitle: String {
        region.isEmpty ? organization : "\(organization) · \(region)"
    }
}

/// Offline-first CIDR/hostname classifier with bounded, negative-caching async reverse-DNS lookups.
public final class EndpointClassifier: @unchecked Sendable {
    public static let shared = EndpointClassifier()

    private enum RDNSResult {
        case resolved(String)
        case unresolved
    }

    private let lock = NSLock()
    private var rdnsCache: [String: RDNSResult] = [:]
    private var inFlightLookups: Set<String> = []
    private let lookupQueue = DispatchQueue(label: "dev.avadlapatla.FlowLens.rdns", qos: .utility, attributes: .concurrent)

    public init() {}

    public func classify(
        remote: NetworkEndpoint,
        local: NetworkEndpoint,
        interfaceName: String,
        isListening: Bool
    ) -> EndpointClassification {
        if isListening {
            if local.host == "::1" {
                return EndpointClassification(organization: "Loopback IPv6", region: "::1")
            }
            if local.isLoopback {
                return EndpointClassification(organization: "localhost", region: "127.0.0.1")
            }
            if local.isWildcard {
                return EndpointClassification(organization: "All Interfaces", region: "Local")
            }
            return EndpointClassification(organization: "LAN", region: local.host)
        }

        let host = remote.host
        if host == "::1" {
            return EndpointClassification(organization: "Loopback IPv6", region: "::1")
        }
        if host == "127.0.0.1" || host == "localhost" || host.hasPrefix("127.") {
            return EndpointClassification(organization: "localhost", region: "127.0.0.1")
        }
        if host.isEmpty || host == "*" {
            if interfaceName == "lo0" {
                return EndpointClassification(organization: "localhost", region: "Loopback")
            }
            return EndpointClassification(organization: "Local Network", region: interfaceName.isEmpty ? "LAN" : interfaceName)
        }

        if isPrivateOrLinkLocal(host) {
            return EndpointClassification(organization: "Local Network", region: "LAN", hostname: cachedHostname(for: host))
        }

        let cached = cachedRDNS(for: host)
        let hostname: String?
        switch cached {
        case .resolved(let name):
            hostname = name
        case .unresolved:
            hostname = nil
        case nil:
            hostname = nil
            scheduleReverseDNSIfNeeded(for: host)
        }

        if let hostname, let fromHost = classifyByHostname(hostname) {
            return EndpointClassification(organization: fromHost.org, region: fromHost.region, hostname: hostname)
        }

        if let byRange = classifyByKnownRange(host) {
            return EndpointClassification(organization: byRange.org, region: byRange.region, hostname: hostname)
        }

        return EndpointClassification(
            organization: hostname ?? host,
            region: "Remote",
            hostname: hostname
        )
    }

    private func isPrivateOrLinkLocal(_ host: String) -> Bool {
        if host.hasSuffix(".local") {
            return true
        }
        if host.contains(":") {
            let lower = host.lowercased()
            return lower.hasPrefix("fe80:") || lower.hasPrefix("fd") || lower.hasPrefix("fc")
        }
        if host.hasPrefix("10.") || host.hasPrefix("192.168.") || host.hasPrefix("169.254.") {
            return true
        }
        if let ipv4 = parseIPv4(host) {
            // 172.16.0.0/12
            return (ipv4 & 0xFFF0_0000) == 0xAC10_0000
        }
        return false
    }

    private func classifyByKnownRange(_ ip: String) -> (org: String, region: String)? {
        if ip.contains(":") {
            let lower = ip.lowercased()
            if lower.hasPrefix("2620:149:") { return ("Apple", "Cloud") }
            if lower.hasPrefix("2606:4700:") { return ("Cloudflare", "CDN") }
            if lower.hasPrefix("2607:f8b0:") { return ("Google", "Cloud") }
            if lower.hasPrefix("2a04:4e42:") { return ("Fastly", "CDN") }
            if lower.hasPrefix("2a03:2880:") { return ("Meta", "Network") }
            if lower.hasPrefix("2603:10") { return ("Microsoft", "Cloud") }
            if lower.hasPrefix("2600:14") { return ("Akamai", "CDN") }
            return nil
        }

        guard let addr = parseIPv4(ip) else { return nil }

        // Apple (17.0.0.0/8)
        if inCIDR(addr, base: 0x1100_0000, prefix: 8) {
            return ("Apple", "Cloud")
        }
        // Cloudflare (1.1.1.0/24, 1.0.0.0/24, 104.16.0.0/13, 104.24.0.0/14, 172.64.0.0/13, 162.159.0.0/16)
        if inCIDR(addr, base: 0x0101_0100, prefix: 24)
            || inCIDR(addr, base: 0x0100_0000, prefix: 24)
            || inCIDR(addr, base: 0x6810_0000, prefix: 13)
            || inCIDR(addr, base: 0x6818_0000, prefix: 14)
            || inCIDR(addr, base: 0xAC40_0000, prefix: 13)
            || inCIDR(addr, base: 0xA29F_0000, prefix: 16) {
            return ("Cloudflare", "CDN")
        }
        // Google (8.8.8.0/24, 8.8.4.0/24, 142.250.0.0/15, 172.217.0.0/16, 216.58.192.0/19)
        if inCIDR(addr, base: 0x0808_0800, prefix: 24)
            || inCIDR(addr, base: 0x0808_0400, prefix: 24)
            || inCIDR(addr, base: 0x8EFA_0000, prefix: 15)
            || inCIDR(addr, base: 0xACD9_0000, prefix: 16)
            || inCIDR(addr, base: 0xD83A_C000, prefix: 19) {
            return ("Google", "Cloud")
        }
        // GitHub (140.82.112.0/20, 185.199.108.0/22, 192.30.252.0/22)
        if inCIDR(addr, base: 0x8C52_7000, prefix: 20)
            || inCIDR(addr, base: 0xB9C7_6C00, prefix: 22)
            || inCIDR(addr, base: 0xC01E_FC00, prefix: 22) {
            return ("GitHub", "Cloud")
        }
        // Fastly (151.101.0.0/16, 199.232.0.0/16)
        if inCIDR(addr, base: 0x9765_0000, prefix: 16)
            || inCIDR(addr, base: 0xC7E8_0000, prefix: 16) {
            return ("Fastly", "CDN")
        }
        // Meta (31.13.64.0/18, 157.240.0.0/16)
        if inCIDR(addr, base: 0x1F0D_4000, prefix: 18)
            || inCIDR(addr, base: 0x9DF0_0000, prefix: 16) {
            return ("Meta", "Network")
        }
        // AWS CloudFront / common EC2 blocks (52.94.0.0/16, 54.230.0.0/16, 99.84.0.0/16, 99.86.0.0/16)
        if inCIDR(addr, base: 0x345E_0000, prefix: 16)
            || inCIDR(addr, base: 0x36E6_0000, prefix: 16)
            || inCIDR(addr, base: 0x6354_0000, prefix: 16)
            || inCIDR(addr, base: 0x6356_0000, prefix: 16) {
            return ("AWS", "Cloud")
        }
        // Akamai (104.64.0.0/10)
        if inCIDR(addr, base: 0x6840_0000, prefix: 10) {
            return ("Akamai", "CDN")
        }

        return nil
    }

    private func parseIPv4(_ ip: String) -> UInt32? {
        var inAddr = in_addr()
        guard inet_pton(AF_INET, ip, &inAddr) == 1 else { return nil }
        return UInt32(bigEndian: inAddr.s_addr)
    }

    private func inCIDR(_ addr: UInt32, base: UInt32, prefix: Int) -> Bool {
        let mask: UInt32 = prefix == 0 ? 0 : (~UInt32(0) << (32 - prefix))
        return (addr & mask) == (base & mask)
    }

    private func classifyByHostname(_ host: String) -> (org: String, region: String)? {
        let h = host.lowercased()
        if h.contains("apple.com") || h.contains("icloud") || h.contains("mzstatic") { return ("Apple", "Cloud") }
        if h.contains("1e100.net") || h.contains("googleusercontent") || h.contains("google") { return ("Google", "Cloud") }
        if h.contains("cloudflare") { return ("Cloudflare", "CDN") }
        if h.contains("amazonaws.com") || h.contains("cloudfront.net") { return ("AWS", "Cloud") }
        if h.contains("fastly") { return ("Fastly", "CDN") }
        if h.contains("akamai") { return ("Akamai", "CDN") }
        if h.contains("github") { return ("GitHub", "Cloud") }
        if h.contains("spotify") { return ("Spotify", "CDN") }
        if h.contains("microsoft") || h.contains("azure") { return ("Microsoft", "Cloud") }
        if h.contains("figma") { return ("Figma", "Cloud") }
        return nil
    }

    private func cachedRDNS(for ip: String) -> RDNSResult? {
        lock.lock()
        defer { lock.unlock() }
        return rdnsCache[ip]
    }

    private func cachedHostname(for ip: String) -> String? {
        if case .resolved(let host) = cachedRDNS(for: ip) {
            return host
        }
        return nil
    }

    private func scheduleReverseDNSIfNeeded(for ip: String) {
        lock.lock()
        if rdnsCache[ip] != nil || inFlightLookups.contains(ip) || inFlightLookups.count >= 16 {
            lock.unlock()
            return
        }
        inFlightLookups.insert(ip)
        lock.unlock()

        lookupQueue.async { [weak self] in
            let resolved = Self.performReverseDNS(ip: ip)
            guard let self else { return }
            self.lock.lock()
            self.inFlightLookups.remove(ip)
            if self.rdnsCache.count >= 1024 {
                self.rdnsCache.removeAll(keepingCapacity: true)
            }
            // Cache both positive and negative results so IPs without PTR records don't retry forever
            self.rdnsCache[ip] = resolved.map { .resolved($0) } ?? .unresolved
            self.lock.unlock()
        }
    }

    private static func performReverseDNS(ip: String) -> String? {
        var hints = addrinfo()
        hints.ai_flags = AI_NUMERICHOST
        hints.ai_family = AF_UNSPEC

        var resultPtr: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo(ip, nil, &hints, &resultPtr) == 0, let addrInfo = resultPtr else {
            return nil
        }
        defer { freeaddrinfo(resultPtr) }

        var hostBuffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let status = getnameinfo(
            addrInfo.pointee.ai_addr,
            addrInfo.pointee.ai_addrlen,
            &hostBuffer,
            socklen_t(hostBuffer.count),
            nil,
            0,
            NI_NAMEREQD
        )
        guard status == 0 else { return nil }
        let bytes = hostBuffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        let host = String(decoding: bytes, as: UTF8.self)
        return host.isEmpty ? nil : host
    }
}
