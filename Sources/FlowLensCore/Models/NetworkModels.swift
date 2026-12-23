import Foundation

public enum TransportProtocol: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case tcp4
    case tcp6
    case udp4
    case udp6
    case unknown

    public var displayName: String {
        switch self {
        case .tcp4, .tcp6: "TCP"
        case .udp4, .udp6: "UDP"
        case .unknown: "NET"
        }
    }

    public var isIPv6: Bool {
        self == .tcp6 || self == .udp6
    }

    public var isUDP: Bool {
        self == .udp4 || self == .udp6
    }
}

public enum SocketState: String, Sendable, Equatable, Hashable, Codable {
    case listen = "LISTEN"
    case established = "ESTABLISHED"
    case synSent = "SYN_SENT"
    case synReceived = "SYN_RECV"
    case finWait1 = "FIN_WAIT_1"
    case finWait2 = "FIN_WAIT_2"
    case closeWait = "CLOSE_WAIT"
    case closing = "CLOSING"
    case lastAck = "LAST_ACK"
    case timeWait = "TIME_WAIT"
    case closed = "CLOSED"
    case udp = "UDP"
    case unknown = "ACTIVE"

    public init(nettopValue: String, proto: TransportProtocol) {
        let normalized = nettopValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "listen": self = .listen
        case "established": self = .established
        case "synsent", "syn_sent": self = .synSent
        case "synreceived", "syn_recv": self = .synReceived
        case "finwait1", "fin_wait_1": self = .finWait1
        case "finwait2", "fin_wait_2": self = .finWait2
        case "closewait", "close_wait": self = .closeWait
        case "closing": self = .closing
        case "lastack", "last_ack": self = .lastAck
        case "timewait", "time_wait": self = .timeWait
        case "closed": self = .closed
        case "":
            self = proto.isUDP ? .udp : .unknown
        default:
            self = .unknown
        }
    }

    public var shortBadge: String {
        switch self {
        case .listen: "LISTEN"
        case .established: "ESTAB"
        case .timeWait: "TIME_WAIT"
        case .closeWait: "CLOSE_WAIT"
        case .udp: "UDP"
        default: rawValue
        }
    }
}

public struct NetworkEndpoint: Sendable, Equatable, Hashable, Codable {
    public let host: String
    public let port: Int?
    public let interfaceZone: String?

    public init(host: String, port: Int?, interfaceZone: String? = nil) {
        self.host = host
        self.port = port
        self.interfaceZone = interfaceZone
    }

    public var isWildcard: Bool {
        host == "*" || host == "0.0.0.0" || host == "::" || host.isEmpty
    }

    public var isLoopback: Bool {
        host == "127.0.0.1" || host == "::1" || host.hasPrefix("127.") || host == "localhost"
    }

    public var formatted: String {
        if let port {
            return "\(host):\(port)"
        }
        return host
    }
}

public struct SocketConnection: Identifiable, Sendable, Equatable, Hashable, Codable {
    public let id: String
    public let pid: Int32
    public let processName: String
    public let proto: TransportProtocol
    public let local: NetworkEndpoint
    public let remote: NetworkEndpoint
    public let interfaceName: String
    public let state: SocketState
    public let bytesInPerSec: Double
    public let bytesOutPerSec: Double
    public let totalBytesIn: UInt64
    public let totalBytesOut: UInt64
    public let destinationOrg: String
    public let destinationRegion: String
    public let reverseHostname: String?

    public init(
        id: String,
        pid: Int32,
        processName: String,
        proto: TransportProtocol,
        local: NetworkEndpoint,
        remote: NetworkEndpoint,
        interfaceName: String,
        state: SocketState,
        bytesInPerSec: Double,
        bytesOutPerSec: Double,
        totalBytesIn: UInt64,
        totalBytesOut: UInt64,
        destinationOrg: String,
        destinationRegion: String,
        reverseHostname: String? = nil
    ) {
        self.id = id
        self.pid = pid
        self.processName = processName
        self.proto = proto
        self.local = local
        self.remote = remote
        self.interfaceName = interfaceName
        self.state = state
        self.bytesInPerSec = bytesInPerSec
        self.bytesOutPerSec = bytesOutPerSec
        self.totalBytesIn = totalBytesIn
        self.totalBytesOut = totalBytesOut
        self.destinationOrg = destinationOrg
        self.destinationRegion = destinationRegion
        self.reverseHostname = reverseHostname
    }

    public var totalBytesPerSec: Double {
        bytesInPerSec + bytesOutPerSec
    }

    public var isListening: Bool {
        if state == .listen { return true }
        if proto.isUDP && remote.isWildcard && local.port != nil {
            return true
        }
        return false
    }

    public var isLocalOnly: Bool {
        isListening || remote.isLoopback || local.isLoopback || interfaceName == "lo0"
    }

    public var protocolLabel: String {
        let port = remote.port ?? local.port
        switch (proto, port) {
        case (.udp4, 443), (.udp6, 443): return "QUIC · 443"
        case (.tcp4, 443), (.tcp6, 443): return "HTTPS · 443"
        case (.tcp4, 80), (.tcp6, 80): return "HTTP · 80"
        case (.udp4, 53), (.udp6, 53), (.tcp4, 53), (.tcp6, 53): return "DNS · 53"
        case (.udp4, 5353), (.udp6, 5353): return "mDNS · 5353"
        case (.tcp4, 5223), (.tcp6, 5223): return "APNs · 5223"
        case (.tcp4, 22), (.tcp6, 22): return "SSH · 22"
        case (_, let p?) where isLocalOnly: return "TCP · :\(p)"
        case (_, let p?): return "\(proto.displayName) · \(p)"
        default: return proto.displayName
        }
    }
}

public struct ProcessMetadata: Sendable, Equatable, Hashable, Codable {
    public let pid: Int32
    public let rawName: String
    public let displayName: String
    public let groupName: String
    public let bundleIdentifier: String?
    public let executablePath: String?
    public let workingDirectory: String?
    public let signingIdentity: String?
    public let isAppleSigned: Bool
    public let iconSymbolFallback: String

    public init(
        pid: Int32,
        rawName: String,
        displayName: String,
        groupName: String,
        bundleIdentifier: String? = nil,
        executablePath: String? = nil,
        workingDirectory: String? = nil,
        signingIdentity: String? = nil,
        isAppleSigned: Bool = false,
        iconSymbolFallback: String = "app.fill"
    ) {
        self.pid = pid
        self.rawName = rawName
        self.displayName = displayName
        self.groupName = groupName
        self.bundleIdentifier = bundleIdentifier
        self.executablePath = executablePath
        self.workingDirectory = workingDirectory
        self.signingIdentity = signingIdentity
        self.isAppleSigned = isAppleSigned
        self.iconSymbolFallback = iconSymbolFallback
    }

    public var shortWorkingDirectory: String? {
        guard let workingDirectory, !workingDirectory.isEmpty else { return nil }
        let home = NSHomeDirectory()
        if workingDirectory.hasPrefix(home) {
            return "~" + workingDirectory.dropFirst(home.count)
        }
        return workingDirectory
    }
}

public struct ProcessTrafficSummary: Identifiable, Sendable, Equatable, Hashable, Codable {
    public let id: String
    public let pids: [Int32]
    public let metadata: ProcessMetadata
    public let bytesInPerSec: Double
    public let bytesOutPerSec: Double
    public let totalBytesIn: UInt64
    public let totalBytesOut: UInt64
    public let connections: [SocketConnection]

    public init(
        id: String,
        pids: [Int32],
        metadata: ProcessMetadata,
        bytesInPerSec: Double,
        bytesOutPerSec: Double,
        totalBytesIn: UInt64,
        totalBytesOut: UInt64,
        connections: [SocketConnection]
    ) {
        self.id = id
        self.pids = pids
        self.metadata = metadata
        self.bytesInPerSec = bytesInPerSec
        self.bytesOutPerSec = bytesOutPerSec
        self.totalBytesIn = totalBytesIn
        self.totalBytesOut = totalBytesOut
        self.connections = connections
    }

    public var totalBytesPerSec: Double {
        bytesInPerSec + bytesOutPerSec
    }

    public var totalSessionBytes: UInt64 {
        totalBytesIn + totalBytesOut
    }

    public var primaryPID: Int32 {
        pids.first ?? metadata.pid
    }

    public var listeningPorts: [Int] {
        let ports = connections.compactMap { $0.isListening ? $0.local.port : nil }
        return Array(Set(ports)).sorted()
    }
}

public struct NetworkSnapshot: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let timestamp: Date
    public let intervalSeconds: TimeInterval
    public let processes: [ProcessTrafficSummary]
    public let totalBytesInPerSec: Double
    public let totalBytesOutPerSec: Double
    public let isMock: Bool

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        intervalSeconds: TimeInterval = 2.0,
        processes: [ProcessTrafficSummary],
        totalBytesInPerSec: Double,
        totalBytesOutPerSec: Double,
        isMock: Bool = false
    ) {
        self.id = id
        self.timestamp = timestamp
        self.intervalSeconds = intervalSeconds
        self.processes = processes
        self.totalBytesInPerSec = totalBytesInPerSec
        self.totalBytesOutPerSec = totalBytesOutPerSec
        self.isMock = isMock
    }

    public var listeningServiceCount: Int {
        processes.filter { !$0.listeningPorts.isEmpty }.count
    }

    public var activeConnectionCount: Int {
        processes.reduce(0) { $0 + $1.connections.count }
    }
}

public struct ThroughputPoint: Identifiable, Sendable, Equatable, Codable {
    public let id: UUID
    public let timestamp: Date
    public let bytesInPerSec: Double
    public let bytesOutPerSec: Double

    public init(
        id: UUID = UUID(),
        timestamp: Date = Date(),
        bytesInPerSec: Double,
        bytesOutPerSec: Double
    ) {
        self.id = id
        self.timestamp = timestamp
        self.bytesInPerSec = bytesInPerSec
        self.bytesOutPerSec = bytesOutPerSec
    }
}

public enum ByteRateFormatter {
    public static func formatRate(_ bytesPerSec: Double) -> String {
        if bytesPerSec < 1 {
            return "0 B/s"
        }
        let units = ["B/s", "KB/s", "MB/s", "GB/s"]
        var value = bytesPerSec
        var unitIndex = 0
        while value >= 1024.0 && unitIndex < units.count - 1 {
            value /= 1024.0
            unitIndex += 1
        }
        if unitIndex == 0 {
            return String(format: "%.0f %@", value, units[unitIndex])
        } else if value >= 100 {
            return String(format: "%.0f %@", value, units[unitIndex])
        } else if value >= 10 {
            return String(format: "%.1f %@", value, units[unitIndex])
        } else {
            return String(format: "%.2f %@", value, units[unitIndex])
        }
    }

    public static func formatTotalBytes(_ bytes: UInt64) -> String {
        let units = ["B", "KB", "MB", "GB", "TB"]
        var value = Double(bytes)
        var unitIndex = 0
        while value >= 1024.0 && unitIndex < units.count - 1 {
            value /= 1024.0
            unitIndex += 1
        }
        if unitIndex == 0 {
            return "\(bytes) B"
        } else if value >= 100 {
            return String(format: "%.0f %@", value, units[unitIndex])
        } else {
            return String(format: "%.2f %@", value, units[unitIndex])
        }
    }
}
