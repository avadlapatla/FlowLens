import Foundation

/// Parsed raw socket entry directly from a `nettop` CSV sample before enrichment.
public struct RawNetTopSocket: Sendable, Equatable, Hashable {
    public let pid: Int32
    public let rawProcessName: String
    public let proto: TransportProtocol
    public let local: NetworkEndpoint
    public let remote: NetworkEndpoint
    public let interfaceName: String
    public let state: SocketState
    public let deltaBytesIn: UInt64
    public let deltaBytesOut: UInt64

    public init(
        pid: Int32,
        rawProcessName: String,
        proto: TransportProtocol,
        local: NetworkEndpoint,
        remote: NetworkEndpoint,
        interfaceName: String,
        state: SocketState,
        deltaBytesIn: UInt64,
        deltaBytesOut: UInt64
    ) {
        self.pid = pid
        self.rawProcessName = rawProcessName
        self.proto = proto
        self.local = local
        self.remote = remote
        self.interfaceName = interfaceName
        self.state = state
        self.deltaBytesIn = deltaBytesIn
        self.deltaBytesOut = deltaBytesOut
    }
}

/// Parsed raw process entry directly from a `nettop` CSV sample.
public struct RawNetTopProcess: Sendable, Equatable, Hashable {
    public let pid: Int32
    public let rawName: String
    public let deltaBytesIn: UInt64
    public let deltaBytesOut: UInt64
    public let sockets: [RawNetTopSocket]

    public init(
        pid: Int32,
        rawName: String,
        deltaBytesIn: UInt64,
        deltaBytesOut: UInt64,
        sockets: [RawNetTopSocket]
    ) {
        self.pid = pid
        self.rawName = rawName
        self.deltaBytesIn = deltaBytesIn
        self.deltaBytesOut = deltaBytesOut
        self.sockets = sockets
    }
}

public struct RawNetTopSample: Sendable, Equatable {
    public let sampleIndex: Int
    public let timestamp: Date
    public let processes: [RawNetTopProcess]

    public init(sampleIndex: Int, timestamp: Date = Date(), processes: [RawNetTopProcess]) {
        self.sampleIndex = sampleIndex
        self.timestamp = timestamp
        self.processes = processes
    }
}

/// Incremental, line-by-line parser for `nettop -n -d -L 0 -s <interval> -x -J interface,state,bytes_in,bytes_out`.
///
/// Key macOS `nettop` invariants handled here:
/// 1. Dynamic column order: `nettop` emits its header on every sample boundary (`,interface,state,bytes_in,bytes_out,`).
/// 2. Delta-mode first sample quirk: sample #1 reports cumulative bytes since socket open; sample #2+ report true deltas.
/// 3. Mixed IPv4/IPv6 port separators: IPv4 uses `:` (`192.168.1.5:443`), IPv6 uses `.` (`fe80::1%en0.59017`, `*.5353`).
/// 4. Blank numeric fields on idle/listening sockets (`tcp4 *:5000<->*:*, ,Listen, , ,`).
public final class NetTopParser {
    private struct ColumnIndices {
        var interface: Int?
        var state: Int?
        var bytesIn: Int?
        var bytesOut: Int?
    }

    private let skipFirstSampleDeltas: Bool
    private var sampleCounter = 0
    private var columnIndices = ColumnIndices()
    private var hasSeenHeader = false

    private var currentProcessPID: Int32?
    private var currentProcessName: String = ""
    private var currentProcessBytesIn: UInt64 = 0
    private var currentProcessBytesOut: UInt64 = 0
    private var currentSockets: [RawNetTopSocket] = []
    private var completedProcesses: [RawNetTopProcess] = []

    public init(skipFirstSampleDeltas: Bool = true) {
        self.skipFirstSampleDeltas = skipFirstSampleDeltas
    }

    /// Feed a single line (without trailing newline) into the incremental parser.
    /// Returns a completed `RawNetTopSample` whenever a new header boundary terminates the previous frame.
    public func ingest(line rawLine: String, now: Date = Date()) -> RawNetTopSample? {
        let line = rawLine.trimmingCharacters(in: CharacterSet(charactersIn: "\r\n"))
        guard !line.isEmpty else { return nil }

        // Header line always begins with a comma: `,interface,state,bytes_in,bytes_out,`
        if line.hasPrefix(",") {
            var emitted: RawNetTopSample?
            if hasSeenHeader {
                emitted = flushSample(now: now)
            }
            parseHeader(line)
            hasSeenHeader = true
            return emitted
        }

        guard hasSeenHeader else { return nil }

        let fields = line.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard let descriptor = fields.first, !descriptor.isEmpty else { return nil }

        let bytesIn = parseUInt64(fields, index: columnIndices.bytesIn)
        let bytesOut = parseUInt64(fields, index: columnIndices.bytesOut)

        if descriptor.contains("<->") {
            // Socket row belonging to current process
            guard let pid = currentProcessPID else { return nil }
            let interfaceName = fieldString(fields, index: columnIndices.interface)
            let stateRaw = fieldString(fields, index: columnIndices.state)

            if let socket = parseSocketDescriptor(
                descriptor,
                pid: pid,
                processName: currentProcessName,
                interfaceName: interfaceName,
                stateRaw: stateRaw,
                bytesIn: bytesIn,
                bytesOut: bytesOut
            ) {
                currentSockets.append(socket)
            }
        } else if let (name, pid) = parseProcessDescriptor(descriptor) {
            finalizeCurrentProcess()
            currentProcessPID = pid
            currentProcessName = name
            currentProcessBytesIn = bytesIn
            currentProcessBytesOut = bytesOut
            currentSockets = []
        }

        return nil
    }

    /// Flush any buffered in-progress sample (useful for finite `-L <N>` runs or unit tests).
    public func flush(now: Date = Date()) -> RawNetTopSample? {
        guard hasSeenHeader else { return nil }
        return flushSample(now: now)
    }

    private func flushSample(now: Date) -> RawNetTopSample? {
        finalizeCurrentProcess()
        sampleCounter += 1

        let processes = completedProcesses
        completedProcesses = []

        guard !processes.isEmpty else { return nil }

        if skipFirstSampleDeltas && sampleCounter == 1 {
            // Zero out cumulative startup bytes while preserving listening sockets and topology
            let zeroed = processes.map { proc in
                RawNetTopProcess(
                    pid: proc.pid,
                    rawName: proc.rawName,
                    deltaBytesIn: 0,
                    deltaBytesOut: 0,
                    sockets: proc.sockets.map { sock in
                        RawNetTopSocket(
                            pid: sock.pid,
                            rawProcessName: sock.rawProcessName,
                            proto: sock.proto,
                            local: sock.local,
                            remote: sock.remote,
                            interfaceName: sock.interfaceName,
                            state: sock.state,
                            deltaBytesIn: 0,
                            deltaBytesOut: 0
                        )
                    }
                )
            }
            return RawNetTopSample(sampleIndex: sampleCounter, timestamp: now, processes: zeroed)
        }

        return RawNetTopSample(sampleIndex: sampleCounter, timestamp: now, processes: processes)
    }

    private func finalizeCurrentProcess() {
        guard let pid = currentProcessPID else { return }
        completedProcesses.append(
            RawNetTopProcess(
                pid: pid,
                rawName: currentProcessName,
                deltaBytesIn: currentProcessBytesIn,
                deltaBytesOut: currentProcessBytesOut,
                sockets: currentSockets
            )
        )
        currentProcessPID = nil
        currentProcessName = ""
        currentProcessBytesIn = 0
        currentProcessBytesOut = 0
        currentSockets = []
    }

    private func parseHeader(_ line: String) {
        let columns = line.split(separator: ",", omittingEmptySubsequences: false).map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        var indices = ColumnIndices()
        for (idx, col) in columns.enumerated() {
            switch col {
            case "interface": indices.interface = idx
            case "state": indices.state = idx
            case "bytes_in": indices.bytesIn = idx
            case "bytes_out": indices.bytesOut = idx
            default: break
            }
        }
        columnIndices = indices
    }

    private func fieldString(_ fields: [String], index: Int?) -> String {
        guard let index, index < fields.count else { return "" }
        return fields[index].trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func parseUInt64(_ fields: [String], index: Int?) -> UInt64 {
        let raw = fieldString(fields, index: index)
        guard !raw.isEmpty else { return 0 }
        return UInt64(raw) ?? 0
    }

    private func parseProcessDescriptor(_ descriptor: String) -> (String, Int32)? {
        guard let dotIndex = descriptor.lastIndex(of: ".") else { return nil }
        let namePart = String(descriptor[..<dotIndex]).trimmingCharacters(in: .whitespaces)
        let pidPart = String(descriptor[descriptor.index(after: dotIndex)...]).trimmingCharacters(in: .whitespaces)
        guard !namePart.isEmpty, let pid = Int32(pidPart), pid >= 0 else { return nil }
        return (namePart, pid)
    }

    private func parseSocketDescriptor(
        _ descriptor: String,
        pid: Int32,
        processName: String,
        interfaceName: String,
        stateRaw: String,
        bytesIn: UInt64,
        bytesOut: UInt64
    ) -> RawNetTopSocket? {
        guard let firstSpace = descriptor.firstIndex(of: " ") else { return nil }
        let protoToken = String(descriptor[..<firstSpace]).lowercased()
        let proto = TransportProtocol(rawValue: protoToken) ?? .unknown

        let pair = String(descriptor[descriptor.index(after: firstSpace)...]).trimmingCharacters(in: .whitespaces)
        guard let arrowRange = pair.range(of: "<->") else { return nil }
        let localRaw = String(pair[..<arrowRange.lowerBound])
        let remoteRaw = String(pair[arrowRange.upperBound...])

        let local = Self.parseEndpoint(localRaw, isIPv6: proto.isIPv6)
        let remote = Self.parseEndpoint(remoteRaw, isIPv6: proto.isIPv6)
        let state = SocketState(nettopValue: stateRaw, proto: proto)

        // Drop completely unbound silent placeholder sockets (`udp4 *:*<->*:*`) with zero traffic
        if local.isWildcard && local.port == nil && remote.isWildcard && remote.port == nil && bytesIn == 0 && bytesOut == 0 && state != .listen {
            return nil
        }

        return RawNetTopSocket(
            pid: pid,
            rawProcessName: processName,
            proto: proto,
            local: local,
            remote: remote,
            interfaceName: interfaceName,
            state: state,
            deltaBytesIn: bytesIn,
            deltaBytesOut: bytesOut
        )
    }

    /// Parses both IPv4 (`192.168.1.5:56181`, `*:5353`) and IPv6 (`fe80::1%en0.59017`, `*.5000`) endpoints.
    public static func parseEndpoint(_ raw: String, isIPv6: Bool) -> NetworkEndpoint {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return NetworkEndpoint(host: "*", port: nil)
        }

        let separator: Character = isIPv6 ? "." : ":"
        var hostPart = trimmed
        var portValue: Int?

        if let sepIndex = trimmed.lastIndex(of: separator) {
            let candidateHost = String(trimmed[..<sepIndex])
            let candidatePort = String(trimmed[trimmed.index(after: sepIndex)...])
            if candidatePort == "*" {
                hostPart = candidateHost
                portValue = nil
            } else if let parsedPort = Int(candidatePort) {
                hostPart = candidateHost
                portValue = parsedPort
            }
        }

        // Split IPv6 scope/zone suffix (`fe80::1%en0`)
        var zone: String?
        if let percentIndex = hostPart.firstIndex(of: "%") {
            zone = String(hostPart[hostPart.index(after: percentIndex)...])
            hostPart = String(hostPart[..<percentIndex])
        }

        return NetworkEndpoint(host: hostPart, port: portValue, interfaceZone: zone)
    }
}
