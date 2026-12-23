import Foundation

/// Runs a single persistent `/usr/bin/nettop` subprocess and streams parsed, enriched `NetworkSnapshot`s.
public final class NetTopStreamService: NetworkStreamProtocol, @unchecked Sendable {
    public let streamName = "Live macOS nettop"

    private let intervalSeconds: TimeInterval
    private let metadataResolver: ProcessMetadataResolver
    private let classifier: EndpointClassifier

    public init(
        intervalSeconds: TimeInterval = 2.0,
        metadataResolver: ProcessMetadataResolver = .shared,
        classifier: EndpointClassifier = .shared
    ) {
        self.intervalSeconds = max(1.0, intervalSeconds)
        self.metadataResolver = metadataResolver
        self.classifier = classifier
    }

    public func snapshots() -> AsyncStream<NetworkSnapshot> {
        let interval = intervalSeconds
        let resolver = metadataResolver
        let classifier = classifier

        return AsyncStream { continuation in
            let runner = NetTopProcessRunner(
                intervalSeconds: interval,
                metadataResolver: resolver,
                classifier: classifier,
                onSnapshot: { snapshot in
                    continuation.yield(snapshot)
                }
            )
            runner.start()

            continuation.onTermination = { _ in
                runner.stop()
            }
        }
    }
}

private final class NetTopProcessRunner: @unchecked Sendable {
    private let intervalSeconds: TimeInterval
    private let metadataResolver: ProcessMetadataResolver
    private let classifier: EndpointClassifier
    private let onSnapshot: @Sendable (NetworkSnapshot) -> Void

    private let queue = DispatchQueue(label: "dev.avadlapatla.FlowLens.nettop", qos: .utility)
    private var parser = NetTopParser(skipFirstSampleDeltas: true)

    private var process: Process?
    private var stdoutPipe: Pipe?
    private var lineBuffer = Data()
    private var isStopped = false
    private var idleFlushWorkItem: DispatchWorkItem?

    // Running session cumulative totals, pruned every frame so closed ephemeral sockets never leak
    private var sessionSocketIn: [String: UInt64] = [:]
    private var sessionSocketOut: [String: UInt64] = [:]
    private var sessionGroupIn: [String: UInt64] = [:]
    private var sessionGroupOut: [String: UInt64] = [:]
    private let maxTrackedGroups = 512

    init(
        intervalSeconds: TimeInterval,
        metadataResolver: ProcessMetadataResolver,
        classifier: EndpointClassifier,
        onSnapshot: @escaping @Sendable (NetworkSnapshot) -> Void
    ) {
        self.intervalSeconds = intervalSeconds
        self.metadataResolver = metadataResolver
        self.classifier = classifier
        self.onSnapshot = onSnapshot
    }

    func start() {
        queue.async { [weak self] in
            self?.spawnProcess()
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isStopped = true
            self.idleFlushWorkItem?.cancel()
            self.idleFlushWorkItem = nil
            self.teardownCurrentProcess()
        }
    }

    private func teardownCurrentProcess() {
        if let pipe = stdoutPipe {
            pipe.fileHandleForReading.readabilityHandler = nil
            try? pipe.fileHandleForReading.close()
        }
        if let proc = process {
            proc.terminationHandler = nil
            if proc.isRunning {
                proc.terminate()
            }
        }
        process = nil
        stdoutPipe = nil
    }

    private func spawnProcess() {
        guard !isStopped else { return }
        teardownCurrentProcess()

        // Reset parser and line buffer on every spawn so sample #1 cumulative totals are zeroed cleanly
        parser = NetTopParser(skipFirstSampleDeltas: true)
        lineBuffer.removeAll(keepingCapacity: true)

        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/nettop")
        proc.arguments = [
            "-n",
            "-d",
            "-L", "0",
            "-s", "\(Int(intervalSeconds))",
            "-x",
            "-J", "interface,state,bytes_in,bytes_out"
        ]

        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice

        pipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            guard let runner = self else { return }
            runner.queue.async {
                runner.consume(data: chunk)
            }
        }

        proc.terminationHandler = { [weak self] _ in
            guard let runner = self else { return }
            runner.queue.asyncAfter(deadline: .now() + 2.0) {
                guard !runner.isStopped else { return }
                runner.spawnProcess()
            }
        }

        do {
            try proc.run()
            self.process = proc
            self.stdoutPipe = pipe
        } catch {
            try? pipe.fileHandleForReading.close()
            queue.asyncAfter(deadline: .now() + 3.0) { [weak self] in
                guard let self, !self.isStopped else { return }
                self.spawnProcess()
            }
        }
    }

    private func consume(data: Data) {
        guard !isStopped else { return }
        lineBuffer.append(data)

        // Single-pass O(N) scan using a cursor instead of shifting Data on every line
        let newline: UInt8 = 0x0A
        var cursor = lineBuffer.startIndex
        var emittedDuringChunk = false

        while cursor < lineBuffer.endIndex,
              let newlineIndex = lineBuffer[cursor...].firstIndex(of: newline) {
            let lineSlice = lineBuffer[cursor..<newlineIndex]
            cursor = lineBuffer.index(after: newlineIndex)

            if let line = String(data: lineSlice, encoding: .utf8),
               let rawSample = parser.ingest(line: line) {
                emit(sample: rawSample)
                emittedDuringChunk = true
            }
        }

        if cursor > lineBuffer.startIndex {
            lineBuffer.removeSubrange(lineBuffer.startIndex..<cursor)
        }

        // Guard against runaway partial lines
        if lineBuffer.count > 1_048_576 {
            lineBuffer.removeAll(keepingCapacity: true)
        }

        // Flush completed nettop frame shortly after burst finishes so display isn't 1 full interval behind
        if emittedDuringChunk {
            idleFlushWorkItem?.cancel()
        }
        scheduleIdleFlush()
    }

    private func scheduleIdleFlush() {
        idleFlushWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isStopped else { return }
            if let flushed = self.parser.flush() {
                self.emit(sample: flushed)
            }
        }
        idleFlushWorkItem = item
        queue.asyncAfter(deadline: .now() + 0.18, execute: item)
    }

    private func emit(sample: RawNetTopSample) {
        let snapshot = enrich(sample: sample)
        onSnapshot(snapshot)
    }

    private func enrich(sample: RawNetTopSample) -> NetworkSnapshot {
        struct GroupBucket {
            var metadata: ProcessMetadata
            var pids: Set<Int32> = []
            var bytesInPerSec: Double = 0
            var bytesOutPerSec: Double = 0
            var connections: [SocketConnection] = []
        }

        var groups: [String: GroupBucket] = [:]
        var activeSocketIDs = Set<String>()
        var totalInPerSec = 0.0
        var totalOutPerSec = 0.0

        for rawProc in sample.processes {
            let meta = metadataResolver.resolve(pid: rawProc.pid, rawName: rawProc.rawName)
            let groupKey = meta.groupName

            let procInRate = Double(rawProc.deltaBytesIn) / intervalSeconds
            let procOutRate = Double(rawProc.deltaBytesOut) / intervalSeconds
            totalInPerSec += procInRate
            totalOutPerSec += procOutRate

            sessionGroupIn[groupKey, default: 0] &+= rawProc.deltaBytesIn
            sessionGroupOut[groupKey, default: 0] &+= rawProc.deltaBytesOut

            var enrichedSockets: [SocketConnection] = []
            enrichedSockets.reserveCapacity(rawProc.sockets.count)

            for rawSock in rawProc.sockets {
                let sockID = "\(rawProc.pid)-\(rawSock.proto.rawValue)-\(rawSock.local.formatted)-\(rawSock.remote.formatted)"
                activeSocketIDs.insert(sockID)

                sessionSocketIn[sockID, default: 0] &+= rawSock.deltaBytesIn
                sessionSocketOut[sockID, default: 0] &+= rawSock.deltaBytesOut

                let classification = classifier.classify(
                    remote: rawSock.remote,
                    local: rawSock.local,
                    interfaceName: rawSock.interfaceName,
                    isListening: rawSock.state == .listen
                )

                let socket = SocketConnection(
                    id: sockID,
                    pid: rawProc.pid,
                    processName: meta.displayName,
                    proto: rawSock.proto,
                    local: rawSock.local,
                    remote: rawSock.remote,
                    interfaceName: rawSock.interfaceName,
                    state: rawSock.state,
                    bytesInPerSec: Double(rawSock.deltaBytesIn) / intervalSeconds,
                    bytesOutPerSec: Double(rawSock.deltaBytesOut) / intervalSeconds,
                    totalBytesIn: sessionSocketIn[sockID, default: 0],
                    totalBytesOut: sessionSocketOut[sockID, default: 0],
                    destinationOrg: classification.organization,
                    destinationRegion: classification.region,
                    reverseHostname: classification.hostname
                )
                enrichedSockets.append(socket)
            }

            if var existing = groups[groupKey] {
                existing.pids.insert(rawProc.pid)
                existing.bytesInPerSec += procInRate
                existing.bytesOutPerSec += procOutRate
                existing.connections.append(contentsOf: enrichedSockets)
                if existing.metadata.bundleIdentifier == nil && meta.bundleIdentifier != nil {
                    existing.metadata = meta
                }
                groups[groupKey] = existing
            } else {
                groups[groupKey] = GroupBucket(
                    metadata: meta,
                    pids: [rawProc.pid],
                    bytesInPerSec: procInRate,
                    bytesOutPerSec: procOutRate,
                    connections: enrichedSockets
                )
            }
        }

        // Prune closed ephemeral sockets to keep memory bounded
        if sessionSocketIn.count > activeSocketIDs.count + 64 {
            sessionSocketIn = sessionSocketIn.filter { activeSocketIDs.contains($0.key) }
            sessionSocketOut = sessionSocketOut.filter { activeSocketIDs.contains($0.key) }
        }
        if sessionGroupIn.count > maxTrackedGroups {
            let activeGroups = Set(groups.keys)
            sessionGroupIn = sessionGroupIn.filter { activeGroups.contains($0.key) }
            sessionGroupOut = sessionGroupOut.filter { activeGroups.contains($0.key) }
        }

        let summaries: [ProcessTrafficSummary] = groups.map { key, bucket in
            ProcessTrafficSummary(
                id: key,
                pids: bucket.pids.sorted(),
                metadata: bucket.metadata,
                bytesInPerSec: bucket.bytesInPerSec,
                bytesOutPerSec: bucket.bytesOutPerSec,
                totalBytesIn: sessionGroupIn[key, default: 0],
                totalBytesOut: sessionGroupOut[key, default: 0],
                connections: bucket.connections.sorted {
                    if $0.totalBytesPerSec != $1.totalBytesPerSec {
                        return $0.totalBytesPerSec > $1.totalBytesPerSec
                    }
                    return $0.id < $1.id
                }
            )
        }.sorted { lhs, rhs in
            if lhs.totalBytesPerSec != rhs.totalBytesPerSec {
                return lhs.totalBytesPerSec > rhs.totalBytesPerSec
            }
            return lhs.metadata.groupName.localizedCaseInsensitiveCompare(rhs.metadata.groupName) == .orderedAscending
        }

        return NetworkSnapshot(
            timestamp: sample.timestamp,
            intervalSeconds: intervalSeconds,
            processes: summaries,
            totalBytesInPerSec: totalInPerSec,
            totalBytesOutPerSec: totalOutPerSec,
            isMock: false
        )
    }
}
