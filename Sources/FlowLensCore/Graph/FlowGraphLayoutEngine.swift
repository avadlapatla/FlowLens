import Foundation

/// Transforms a `NetworkSnapshot` into a structured 3-column `FlowGraph`:
/// `Source Column (Apps or Local Services)` -> `Ribbons` -> `Destination Column (Orgs or Local Bindings)`.
public struct FlowGraphLayoutEngine: Sendable {
    public let maxSourceNodes: Int
    public let maxDestinationNodes: Int

    public init(maxSourceNodes: Int = 7, maxDestinationNodes: Int = 6) {
        self.maxSourceNodes = maxSourceNodes
        self.maxDestinationNodes = maxDestinationNodes
    }

    public func buildGraph(
        from snapshot: NetworkSnapshot,
        mode: ViewMode,
        filter: FilterPreset,
        searchText: String,
        focusedNodeID: String?
    ) -> FlowGraph {
        switch mode {
        case .flow:
            return buildRemoteFlowGraph(
                from: snapshot,
                filter: filter,
                searchText: searchText,
                focusedNodeID: focusedNodeID
            )
        case .localPorts:
            return buildLocalPortsGraph(
                from: snapshot,
                searchText: searchText,
                focusedNodeID: focusedNodeID
            )
        }
    }

    private func buildRemoteFlowGraph(
        from snapshot: NetworkSnapshot,
        filter: FilterPreset,
        searchText: String,
        focusedNodeID: String?
    ) -> FlowGraph {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var candidateProcesses: [ProcessTrafficSummary] = []
        var idleHidden = 0

        for proc in snapshot.processes {
            let remoteConns = proc.connections.filter { !$0.isListening && !$0.remote.isLoopback && !$0.remote.isWildcard }
            let hasRemote = !remoteConns.isEmpty || (proc.connections.isEmpty && proc.totalBytesPerSec > 0)
            guard hasRemote else { continue }

            let remoteIn = remoteConns.isEmpty ? proc.bytesInPerSec : remoteConns.reduce(0) { $0 + $1.bytesInPerSec }
            let remoteOut = remoteConns.isEmpty ? proc.bytesOutPerSec : remoteConns.reduce(0) { $0 + $1.bytesOutPerSec }
            let rate = remoteIn + remoteOut

            if !query.isEmpty {
                let matchesProc = proc.metadata.groupName.lowercased().contains(query)
                    || proc.metadata.displayName.lowercased().contains(query)
                    || remoteConns.contains(where: {
                        $0.destinationOrg.lowercased().contains(query)
                            || $0.destinationRegion.lowercased().contains(query)
                            || ($0.reverseHostname?.lowercased().contains(query) ?? false)
                            || $0.remote.host.lowercased().contains(query)
                    })
                guard matchesProc else { continue }
            }

            switch filter {
            case .activeOnly:
                if rate < 1.0 && focusedNodeID != "src:\(proc.id)" {
                    idleHidden += 1
                    continue
                }
            case .highBandwidth:
                if rate < 50_000.0 && focusedNodeID != "src:\(proc.id)" {
                    idleHidden += 1
                    continue
                }
            case .all:
                break
            }

            candidateProcesses.append(
                ProcessTrafficSummary(
                    id: proc.id,
                    pids: proc.pids,
                    metadata: proc.metadata,
                    bytesInPerSec: remoteIn,
                    bytesOutPerSec: remoteOut,
                    totalBytesIn: proc.totalBytesIn,
                    totalBytesOut: proc.totalBytesOut,
                    connections: remoteConns
                )
            )
        }

        // Deterministic sort with alphabetical tie-breaker
        candidateProcesses.sort { lhs, rhs in
            if lhs.totalBytesPerSec != rhs.totalBytesPerSec {
                return lhs.totalBytesPerSec > rhs.totalBytesPerSec
            }
            return lhs.metadata.groupName.localizedCaseInsensitiveCompare(rhs.metadata.groupName) == .orderedAscending
        }
        let visibleProcs = Array(candidateProcesses.prefix(maxSourceNodes))

        struct DestBucket {
            let id: String
            let title: String
            var bytesIn: Double = 0
            var bytesOut: Double = 0
            var totalIn: UInt64 = 0
            var totalOut: UInt64 = 0
            var processIDs: Set<String> = []
            var connections: [SocketConnection] = []
        }

        var destBuckets: [String: DestBucket] = [:]
        var pairTraffic: [String: (srcID: String, destID: String, inRate: Double, outRate: Double, count: Int, protoLabel: String?)] = [:]

        for proc in visibleProcs {
            let srcID = "src:\(proc.id)"
            let conns = proc.connections

            if conns.isEmpty {
                let destID = "dst:Remote Network"
                var bucket = destBuckets[destID] ?? DestBucket(id: destID, title: "Remote Network")
                bucket.bytesIn += proc.bytesInPerSec
                bucket.bytesOut += proc.bytesOutPerSec
                bucket.totalIn &+= proc.totalBytesIn
                bucket.totalOut &+= proc.totalBytesOut
                bucket.processIDs.insert(proc.id)
                destBuckets[destID] = bucket

                let edgeKey = "\(srcID)->\(destID)"
                pairTraffic[edgeKey] = (srcID, destID, proc.bytesInPerSec, proc.bytesOutPerSec, 1, nil)
                continue
            }

            for conn in conns {
                let destTitle = conn.destinationRegion.isEmpty
                    ? conn.destinationOrg
                    : "\(conn.destinationOrg) · \(conn.destinationRegion)"
                let destID = "dst:\(destTitle)"

                var bucket = destBuckets[destID] ?? DestBucket(id: destID, title: destTitle)
                bucket.bytesIn += conn.bytesInPerSec
                bucket.bytesOut += conn.bytesOutPerSec
                bucket.totalIn &+= conn.totalBytesIn
                bucket.totalOut &+= conn.totalBytesOut
                bucket.processIDs.insert(proc.id)
                bucket.connections.append(conn)
                destBuckets[destID] = bucket

                let edgeKey = "\(srcID)->\(destID)"
                var existing = pairTraffic[edgeKey] ?? (srcID, destID, 0, 0, 0, conn.protocolLabel)
                existing.inRate += conn.bytesInPerSec
                existing.outRate += conn.bytesOutPerSec
                existing.count += 1
                if conn.totalBytesPerSec > 0 {
                    existing.protoLabel = conn.protocolLabel
                }
                pairTraffic[edgeKey] = existing
            }
        }

        let sortedDests = destBuckets.values.sorted { lhs, rhs in
            let lRate = lhs.bytesIn + lhs.bytesOut
            let rRate = rhs.bytesIn + rhs.bytesOut
            if lRate != rRate { return lRate > rRate }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }
        let keptDests = Array(sortedDests.prefix(maxDestinationNodes))
        let overflowDests = Array(sortedDests.dropFirst(maxDestinationNodes))
        let keptDestIDs = Set(keptDests.map(\.id))

        var finalDestBuckets = keptDests
        var overflowID: String?
        if !overflowDests.isEmpty {
            let oid = "dst:__other__"
            overflowID = oid
            var other = DestBucket(id: oid, title: "Other (\(overflowDests.count))")
            for d in overflowDests {
                other.bytesIn += d.bytesIn
                other.bytesOut += d.bytesOut
                other.totalIn &+= d.totalIn
                other.totalOut &+= d.totalOut
                other.processIDs.formUnion(d.processIDs)
                other.connections.append(contentsOf: d.connections)
            }
            finalDestBuckets.append(other)
        }

        let sourceNodes: [FlowNode] = visibleProcs.enumerated().map { idx, proc in
            let ny = evenlySpacedY(index: idx, total: visibleProcs.count)
            let rateText = proc.bytesOutPerSec > proc.bytesInPerSec * 1.25
                ? "\(ByteRateFormatter.formatRate(proc.bytesOutPerSec)) ↑"
                : "\(ByteRateFormatter.formatRate(proc.bytesInPerSec)) ↓"

            return FlowNode(
                id: "src:\(proc.id)",
                side: .source,
                title: proc.metadata.groupName,
                subtitle: rateText,
                secondaryBadge: proc.pids.count > 1 ? "\(proc.pids.count) procs" : nil,
                pid: proc.primaryPID,
                bundleIdentifier: proc.metadata.bundleIdentifier,
                executablePath: proc.metadata.executablePath,
                iconSymbol: proc.metadata.iconSymbolFallback,
                bytesInPerSec: proc.bytesInPerSec,
                bytesOutPerSec: proc.bytesOutPerSec,
                totalBytesIn: proc.totalBytesIn,
                totalBytesOut: proc.totalBytesOut,
                connectionCount: proc.connections.count,
                isListening: false,
                normalizedY: ny,
                relatedProcessIDs: [proc.id],
                relatedConnections: proc.connections
            )
        }

        let destinationNodes: [FlowNode] = finalDestBuckets.enumerated().map { idx, bucket in
            let ny = evenlySpacedY(index: idx, total: finalDestBuckets.count)
            let totalRate = bucket.bytesIn + bucket.bytesOut
            return FlowNode(
                id: bucket.id,
                side: .destination,
                title: bucket.title,
                subtitle: ByteRateFormatter.formatRate(totalRate),
                iconSymbol: destinationSymbol(for: bucket.title),
                bytesInPerSec: bucket.bytesIn,
                bytesOutPerSec: bucket.bytesOut,
                totalBytesIn: bucket.totalIn,
                totalBytesOut: bucket.totalOut,
                connectionCount: bucket.connections.count,
                isGroupOther: bucket.id == overflowID,
                normalizedY: ny,
                relatedProcessIDs: Array(bucket.processIDs).sorted(),
                relatedConnections: bucket.connections
            )
        }

        var mergedEdges: [String: (srcID: String, dstID: String, inRate: Double, outRate: Double, count: Int, label: String?)] = [:]
        for entry in pairTraffic.values {
            let targetID = keptDestIDs.contains(entry.destID) ? entry.destID : (overflowID ?? entry.destID)
            let key = "\(entry.srcID)->\(targetID)"
            var cur = mergedEdges[key] ?? (entry.srcID, targetID, 0, 0, 0, entry.protoLabel)
            cur.inRate += entry.inRate
            cur.outRate += entry.outRate
            cur.count += entry.count
            mergedEdges[key] = cur
        }

        let maxRate = max(1024.0, mergedEdges.values.map { $0.inRate + $0.outRate }.max() ?? 1024.0)
        let sortedEdgeValues = mergedEdges.values.sorted { lhs, rhs in
            let lRate = lhs.inRate + lhs.outRate
            let rRate = rhs.inRate + rhs.outRate
            if lRate != rRate { return lRate > rRate }
            return "\(lhs.srcID)->\(lhs.dstID)" < "\(rhs.srcID)->\(rhs.dstID)"
        }

        let edges: [FlowEdge] = sortedEdgeValues.enumerated().map { idx, item in
            let total = item.inRate + item.outRate
            let weight = logarithmicWeight(rate: total, maxRate: maxRate)
            let direction: FlowDirection = item.outRate > item.inRate * 1.25
                ? .upload
                : (item.inRate > 0 ? .download : .balanced)
            let showLabel = idx < 2 ? item.label : nil

            return FlowEdge(
                id: "\(item.srcID)->\(item.dstID)",
                sourceID: item.srcID,
                destinationID: item.dstID,
                bytesInPerSec: item.inRate,
                bytesOutPerSec: item.outRate,
                connectionCount: item.count,
                label: showLabel,
                normalizedWeight: weight,
                direction: direction
            )
        }

        return FlowGraph(
            sourceNodes: sourceNodes,
            destinationNodes: destinationNodes,
            edges: edges,
            hiddenIdleCount: idleHidden,
            focusedNodeID: focusedNodeID
        )
    }

    private func buildLocalPortsGraph(
        from snapshot: NetworkSnapshot,
        searchText: String,
        focusedNodeID: String?
    ) -> FlowGraph {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        var localServices: [ProcessTrafficSummary] = []
        for proc in snapshot.processes {
            let localConns = proc.connections.filter { $0.isListening || $0.isLocalOnly }
            guard !localConns.isEmpty else { continue }

            if !query.isEmpty {
                let portMatch = localConns.contains { conn in
                    if let p = conn.local.port, "\(p)".contains(query) { return true }
                    return conn.local.host.lowercased().contains(query)
                }
                let nameMatch = proc.metadata.groupName.lowercased().contains(query)
                    || proc.metadata.displayName.lowercased().contains(query)
                    || (proc.metadata.workingDirectory?.lowercased().contains(query) ?? false)
                guard portMatch || nameMatch else { continue }
            }

            let inRate = localConns.reduce(0.0) { $0 + $1.bytesInPerSec }
            let outRate = localConns.reduce(0.0) { $0 + $1.bytesOutPerSec }

            localServices.append(
                ProcessTrafficSummary(
                    id: proc.id,
                    pids: proc.pids,
                    metadata: proc.metadata,
                    bytesInPerSec: inRate,
                    bytesOutPerSec: outRate,
                    totalBytesIn: proc.totalBytesIn,
                    totalBytesOut: proc.totalBytesOut,
                    connections: localConns
                )
            )
        }

        localServices.sort { lhs, rhs in
            if lhs.listeningPorts.isEmpty != rhs.listeningPorts.isEmpty {
                return !lhs.listeningPorts.isEmpty
            }
            if lhs.totalBytesPerSec != rhs.totalBytesPerSec {
                return lhs.totalBytesPerSec > rhs.totalBytesPerSec
            }
            let lPort = lhs.listeningPorts.first ?? Int.max
            let rPort = rhs.listeningPorts.first ?? Int.max
            if lPort != rPort { return lPort < rPort }
            return lhs.metadata.displayName.localizedCaseInsensitiveCompare(rhs.metadata.displayName) == .orderedAscending
        }

        let visibleServices = Array(localServices.prefix(maxSourceNodes))

        struct BindingBucket {
            let id: String
            let title: String
            var bytesIn: Double = 0
            var bytesOut: Double = 0
            var serviceIDs: Set<String> = []
            var connections: [SocketConnection] = []
        }

        var bindings: [String: BindingBucket] = [:]
        var edgeMap: [String: (srcID: String, dstID: String, inRate: Double, outRate: Double, count: Int, stateLabel: String)] = [:]

        for service in visibleServices {
            let srcID = "src:\(service.id)"
            for conn in service.connections {
                let bindingTitle: String
                let scopeLabel: String
                if conn.local.host == "::1" || (conn.proto.isIPv6 && conn.local.isLoopback) {
                    bindingTitle = "Loopback IPv6 (::1)"
                    scopeLabel = "Loopback"
                } else if conn.local.isLoopback || conn.interfaceName == "lo0" {
                    bindingTitle = "localhost (127.0.0.1)"
                    scopeLabel = "Loopback"
                } else if conn.local.isWildcard {
                    bindingTitle = "All Interfaces (*)"
                    scopeLabel = "All"
                } else {
                    bindingTitle = "LAN (\(conn.local.host))"
                    scopeLabel = "LAN"
                }

                let dstID = "dst:\(bindingTitle)"
                var bucket = bindings[dstID] ?? BindingBucket(id: dstID, title: bindingTitle)
                bucket.bytesIn += conn.bytesInPerSec
                bucket.bytesOut += conn.bytesOutPerSec
                bucket.serviceIDs.insert(service.id)
                bucket.connections.append(conn)
                bindings[dstID] = bucket

                let key = "\(srcID)->\(dstID)"
                let label = conn.state == .established
                    ? "ESTABLISHED"
                    : "\(conn.proto.displayName) · \(scopeLabel)"
                var existing = edgeMap[key] ?? (srcID, dstID, 0, 0, 0, label)
                existing.inRate += conn.bytesInPerSec
                existing.outRate += conn.bytesOutPerSec
                existing.count += 1
                if conn.state == .established {
                    existing.stateLabel = "ESTABLISHED"
                }
                edgeMap[key] = existing
            }
        }

        let sortedBindings = bindings.values.sorted { lhs, rhs in
            if lhs.serviceIDs.count != rhs.serviceIDs.count {
                return lhs.serviceIDs.count > rhs.serviceIDs.count
            }
            let lRate = lhs.bytesIn + lhs.bytesOut
            let rRate = rhs.bytesIn + rhs.bytesOut
            if lRate != rRate { return lRate > rRate }
            return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
        }

        let sourceNodes: [FlowNode] = visibleServices.enumerated().map { idx, svc in
            let ny = evenlySpacedY(index: idx, total: visibleServices.count)
            let portPrefix = svc.listeningPorts.first.map { ":\($0) · " } ?? ""
            let dirSuffix = svc.metadata.shortWorkingDirectory.map { " · \($0)" } ?? ""
            let subtitle = "\(portPrefix)PID \(svc.primaryPID)\(dirSuffix)"

            return FlowNode(
                id: "src:\(svc.id)",
                side: .source,
                title: svc.metadata.displayName,
                subtitle: subtitle,
                secondaryBadge: svc.listeningPorts.isEmpty ? "LOCAL" : "LISTEN",
                pid: svc.primaryPID,
                bundleIdentifier: svc.metadata.bundleIdentifier,
                executablePath: svc.metadata.executablePath,
                iconSymbol: svc.metadata.iconSymbolFallback,
                bytesInPerSec: svc.bytesInPerSec,
                bytesOutPerSec: svc.bytesOutPerSec,
                totalBytesIn: svc.totalBytesIn,
                totalBytesOut: svc.totalBytesOut,
                connectionCount: svc.connections.count,
                isListening: !svc.listeningPorts.isEmpty,
                normalizedY: ny,
                relatedProcessIDs: [svc.id],
                relatedConnections: svc.connections
            )
        }

        let destinationNodes: [FlowNode] = sortedBindings.enumerated().map { idx, bucket in
            let ny = evenlySpacedY(index: idx, total: sortedBindings.count)
            let svcCount = bucket.serviceIDs.count
            let rate = bucket.bytesIn + bucket.bytesOut
            let ratePart = rate > 0 ? " · \(ByteRateFormatter.formatRate(rate))" : ""
            let subtitle = "\(svcCount) service\(svcCount == 1 ? "" : "s")\(ratePart)"

            return FlowNode(
                id: bucket.id,
                side: .destination,
                title: bucket.title,
                subtitle: subtitle,
                iconSymbol: "network",
                bytesInPerSec: bucket.bytesIn,
                bytesOutPerSec: bucket.bytesOut,
                connectionCount: bucket.connections.count,
                isListening: true,
                normalizedY: ny,
                relatedProcessIDs: Array(bucket.serviceIDs).sorted(),
                relatedConnections: bucket.connections
            )
        }

        let maxRate = max(1024.0, edgeMap.values.map { $0.inRate + $0.outRate }.max() ?? 1024.0)
        let sortedEdges = edgeMap.values.sorted { lhs, rhs in
            let lRate = lhs.inRate + lhs.outRate
            let rRate = rhs.inRate + rhs.outRate
            if lRate != rRate { return lRate > rRate }
            return "\(lhs.srcID)->\(lhs.dstID)" < "\(rhs.srcID)->\(rhs.dstID)"
        }

        let edges: [FlowEdge] = sortedEdges.enumerated().map { idx, item in
            let total = item.inRate + item.outRate
            let weight = total > 0 ? logarithmicWeight(rate: total, maxRate: maxRate) : 0.25
            let direction: FlowDirection = item.outRate > item.inRate * 1.2 ? .upload : .download
            return FlowEdge(
                id: "\(item.srcID)->\(item.dstID)",
                sourceID: item.srcID,
                destinationID: item.dstID,
                bytesInPerSec: item.inRate,
                bytesOutPerSec: item.outRate,
                connectionCount: item.count,
                label: idx < 2 ? item.stateLabel : nil,
                normalizedWeight: weight,
                direction: direction
            )
        }

        return FlowGraph(
            sourceNodes: sourceNodes,
            destinationNodes: destinationNodes,
            edges: edges,
            hiddenIdleCount: 0,
            focusedNodeID: focusedNodeID
        )
    }

    private func evenlySpacedY(index: Int, total: Int) -> Double {
        guard total > 1 else { return 0.5 }
        let padding = 0.12
        let span = 1.0 - (padding * 2.0)
        return padding + (Double(index) / Double(total - 1)) * span
    }

    private func logarithmicWeight(rate: Double, maxRate: Double) -> Double {
        let clampedRate = max(1.0, rate)
        let clampedMax = max(10.0, maxRate)
        let ratio = log10(clampedRate + 10.0) / log10(clampedMax + 10.0)
        return min(1.0, max(0.18, ratio))
    }

    private func destinationSymbol(for title: String) -> String {
        let lower = title.lowercased()
        if lower.contains("apple") { return "apple.logo" }
        if lower.contains("cloudflare") { return "cloud.fill" }
        if lower.contains("aws") || lower.contains("google") || lower.contains("microsoft") { return "server.rack" }
        if lower.contains("spotify") { return "music.note.list" }
        if lower.contains("local") { return "house.fill" }
        return "globe.americas.fill"
    }
}
