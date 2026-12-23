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

/// Offline-first IP/ASN prefix classifier + non-blocking cached reverse-DNS resolver.
/// Zero external API calls; zero server costs.
public final class EndpointClassifier: @unchecked Sendable {
    public static let shared = EndpointClassifier()

    private let lock = NSLock()
    private var rdnsCache: [String: String] = [:]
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
            if local.isLoopback {
                return EndpointClassification(organization: "localhost", region: "127.0.0.1")
            }
            if local.host == "::1" {
                return EndpointClassification(organization: "Loopback IPv6", region: "::1")
            }
            if local.isWildcard {
                return EndpointClassification(organization: "All Interfaces", region: "Local")
            }
            return EndpointClassification(organization: "LAN", region: local.host)
        }

        let host = remote.host
        if host == "127.0.0.1" || host == "localhost" || host.hasPrefix("127.") {
            return EndpointClassification(organization: "localhost", region: "127.0.0.1")
        }
        if host == "::1" {
            return EndpointClassification(organization: "Loopback IPv6", region: "::1")
        }
        if host.isEmpty || host == "*" {
            if interfaceName == "lo0" {
                return EndpointClassification(organization: "localhost", region: "Loopback")
            }
            return EndpointClassification(organization: "Local Network", region: interfaceName.isEmpty ? "LAN" : interfaceName)
        }

        // Private LAN & Link-Local ranges
        if isPrivateOrLinkLocal(host) {
            return EndpointClassification(organization: "Local Network", region: "LAN", hostname: cachedReverseDNS(for: host))
        }

        let hostname = cachedReverseDNS(for: host)
        if let hostname, let fromHost = classifyByHostname(hostname) {
            return EndpointClassification(organization: fromHost.org, region: fromHost.region, hostname: hostname)
        }

        if let byPrefix = classifyByIPPrefix(host) {
            return EndpointClassification(organization: byPrefix.org, region: byPrefix.region, hostname: hostname)
        }

        // Trigger background reverse DNS lookup for next tick without blocking
        scheduleReverseDNSIfNeeded(for: host)

        return EndpointClassification(
            organization: hostname ?? host,
            region: "Remote",
            hostname: hostname
        )
    }

    private func isPrivateOrLinkLocal(_ host: String) -> Bool {
        if host.hasPrefix("10.")
            || host.hasPrefix("192.168.")
            || host.hasPrefix("169.254.")
            || host.hasPrefix("fe80:")
            || host.hasPrefix("fd")
            || host.hasPrefix("fc")
            || host.hasSuffix(".local") {
            return true
        }
        if host.hasPrefix("172.") {
            let parts = host.split(separator: ".")
            if parts.count >= 2, let second = Int(parts[1]), (16...31).contains(second) {
                return true
            }
        }
        return false
    }

    private func classifyByIPPrefix(_ ip: String) -> (org: String, region: String)? {
        // Apple (17.0.0.0/8)
        if ip.hasPrefix("17.") || ip.hasPrefix("2620:149:") {
            return ("Apple", "United States")
        }
        // Cloudflare
        if ip.hasPrefix("1.1.1.") || ip.hasPrefix("1.0.0.")
            || ip.hasPrefix("104.16.") || ip.hasPrefix("104.17.") || ip.hasPrefix("104.18.") || ip.hasPrefix("104.19.")
            || ip.hasPrefix("104.20.") || ip.hasPrefix("104.21.") || ip.hasPrefix("104.22.") || ip.hasPrefix("104.24.")
            || ip.hasPrefix("172.64.") || ip.hasPrefix("172.65.") || ip.hasPrefix("172.66.") || ip.hasPrefix("172.67.")
            || ip.hasPrefix("162.159.") || ip.hasPrefix("2606:4700:") {
            return ("Cloudflare", "Global")
        }
        // Google
        if ip.hasPrefix("8.8.") || ip.hasPrefix("142.250.") || ip.hasPrefix("142.251.")
            || ip.hasPrefix("172.217.") || ip.hasPrefix("216.58.") || ip.hasPrefix("34.")
            || ip.hasPrefix("35.") || ip.hasPrefix("2607:f8b0:") {
            return ("Google", "United States")
        }
        // GitHub
        if ip.hasPrefix("140.82.") || ip.hasPrefix("185.199.") || ip.hasPrefix("192.30.252.") {
            return ("GitHub", "United States")
        }
        // Fastly
        if ip.hasPrefix("151.101.") || ip.hasPrefix("199.232.") || ip.hasPrefix("2a04:4e42:") {
            return ("Fastly", "Global")
        }
        // AWS common ranges
        if ip.hasPrefix("3.") || ip.hasPrefix("13.") || ip.hasPrefix("18.")
            || ip.hasPrefix("52.") || ip.hasPrefix("54.") || ip.hasPrefix("99.84.") || ip.hasPrefix("99.86.") {
            return ("AWS", "US-West")
        }
        // Microsoft / Azure
        if ip.hasPrefix("20.") || ip.hasPrefix("40.") || ip.hasPrefix("51.104.") || ip.hasPrefix("2603:10") {
            return ("Microsoft", "Global")
        }
        // Meta
        if ip.hasPrefix("31.13.") || ip.hasPrefix("157.240.") || ip.hasPrefix("2a03:2880:") {
            return ("Meta", "United States")
        }
        // Akamai
        if ip.hasPrefix("23.") || ip.hasPrefix("104.64.") || ip.hasPrefix("104.80.") || ip.hasPrefix("2600:14") {
            return ("Akamai", "Global")
        }
        return nil
    }

    private func classifyByHostname(_ host: String) -> (org: String, region: String)? {
        let h = host.lowercased()
        if h.contains("apple.com") || h.contains("icloud") || h.contains("mzstatic") { return ("Apple", "United States") }
        if h.contains("1e100.net") || h.contains("googleusercontent") || h.contains("google") { return ("Google", "United States") }
        if h.contains("cloudflare") { return ("Cloudflare", "Global") }
        if h.contains("amazonaws.com") || h.contains("cloudfront.net") { return ("AWS", "US-West") }
        if h.contains("fastly") { return ("Fastly", "Global") }
        if h.contains("akamai") { return ("Akamai", "Global") }
        if h.contains("github") { return ("GitHub", "United States") }
        if h.contains("spotify") { return ("Spotify CDN", "Europe") }
        if h.contains("microsoft") || h.contains("azure") { return ("Microsoft", "Global") }
        if h.contains("figma") { return ("Figma", "United States") }
        return nil
    }

    private func cachedReverseDNS(for ip: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return rdnsCache[ip]
    }

    private func scheduleReverseDNSIfNeeded(for ip: String) {
        lock.lock()
        if rdnsCache[ip] != nil || inFlightLookups.contains(ip) || inFlightLookups.count > 24 {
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
            if let resolved {
                if self.rdnsCache.count > 1024 {
                    self.rdnsCache.removeAll(keepingCapacity: true)
                }
                self.rdnsCache[ip] = resolved
            }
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
