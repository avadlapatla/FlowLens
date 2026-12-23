import Foundation
import Testing
@testable import FlowLensCore

@Suite("FlowLensCore Unit Tests")
struct FlowLensCoreTests {
    @Test("NetTopParser handles dynamic headers, first-sample delta discard, IPv4/IPv6 ports, and listening sockets")
    func netTopParserRealSample() {
        let parser = NetTopParser(skipFirstSampleDeltas: true)

        let sampleLines = [
            ",interface,state,bytes_in,bytes_out,",
            "apsd.387,,,312441,654308,",
            "tcp4 192.168.86.62:56181<->17.57.144.184:5223,en0,Established,312441,654308,",
            "ControlCenter.676,,,0,0,",
            "tcp6 *.5000<->*.*,,Listen,,,",
            "tcp4 *:7000<->*:*,,Listen,,,",
            "identityservice.664,,,1996,1986,",
            "tcp6 fe80::cecf:31e5:29a5:865e%utun4.1026<->fe80::2ef1:3588:1329:1a6c%utun4.1025,utun4,Established,976,970,",
            "udp4 *:*<->*:*,,,,,",
            ",interface,state,bytes_in,bytes_out,",
            "apsd.387,,,4096,1024,",
            "tcp4 192.168.86.62:56181<->17.57.144.184:5223,en0,Established,4096,1024,"
        ]

        var samples: [RawNetTopSample] = []
        for line in sampleLines {
            if let s = parser.ingest(line: line) {
                samples.append(s)
            }
        }
        if let final = parser.flush() {
            samples.append(final)
        }

        #expect(samples.count == 2)

        let first = samples[0]
        #expect(first.sampleIndex == 1)
        #expect(first.processes.count == 3)
        let apsd1 = first.processes.first { $0.pid == 387 }
        #expect(apsd1?.deltaBytesIn == 0)
        #expect(apsd1?.sockets.first?.remote.host == "17.57.144.184")
        #expect(apsd1?.sockets.first?.remote.port == 5223)

        let cc = first.processes.first { $0.pid == 676 }
        #expect(cc?.sockets.count == 2)
        #expect(cc?.sockets.allSatisfy { $0.state == .listen } == true)
        #expect(cc?.sockets.first?.local.port == 5000)

        let ids = first.processes.first { $0.pid == 664 }
        #expect(ids?.sockets.count == 1)
        #expect(ids?.sockets.first?.local.port == 1026)
        #expect(ids?.sockets.first?.local.interfaceZone == "utun4")
        #expect(ids?.sockets.first?.remote.port == 1025)

        let second = samples[1]
        #expect(second.sampleIndex == 2)
        let apsd2 = second.processes.first { $0.pid == 387 }
        #expect(apsd2?.deltaBytesIn == 4096)
        #expect(apsd2?.deltaBytesOut == 1024)
    }

    @Test("EndpointClassifier distinguishes IPv6 ::1 from IPv4 127.0.0.1 and validates CIDRs accurately")
    func endpointClassifierAccuracy() {
        let classifier = EndpointClassifier()

        let ipv6Listen = classifier.classify(
            remote: NetworkEndpoint(host: "*", port: nil),
            local: NetworkEndpoint(host: "::1", port: 5173),
            interfaceName: "lo0",
            isListening: true
        )
        #expect(ipv6Listen.organization == "Loopback IPv6")
        #expect(ipv6Listen.region == "::1")

        let ipv4Listen = classifier.classify(
            remote: NetworkEndpoint(host: "*", port: nil),
            local: NetworkEndpoint(host: "127.0.0.1", port: 3000),
            interfaceName: "lo0",
            isListening: true
        )
        #expect(ipv4Listen.organization == "localhost")

        // Verify Apple 17/8 and Cloudflare 104.16/13 match, while non-cloud 18.0.0.1 is not mislabeled AWS
        let apple = classifier.classify(
            remote: NetworkEndpoint(host: "17.57.144.184", port: 5223),
            local: NetworkEndpoint(host: "192.168.1.5", port: 50000),
            interfaceName: "en0",
            isListening: false
        )
        #expect(apple.organization == "Apple")

        let nonCloud = classifier.classify(
            remote: NetworkEndpoint(host: "18.0.0.1", port: 443),
            local: NetworkEndpoint(host: "192.168.1.5", port: 50001),
            interfaceName: "en0",
            isListening: false
        )
        #expect(nonCloud.organization != "AWS")
    }

    @Test("FlowGraphLayoutEngine aggregates destinations, populates labeledEdges, and labels UDP local ports accurately")
    func layoutEngineFanOutAndLocalPorts() {
        let engine = FlowGraphLayoutEngine(maxSourceNodes: 5, maxDestinationNodes: 2)
        let meta = ProcessMetadata(pid: 100, rawName: "Chrome", displayName: "Google Chrome", groupName: "Google Chrome")

        let conns = [
            SocketConnection(
                id: "c1", pid: 100, processName: "Google Chrome", proto: .udp4,
                local: NetworkEndpoint(host: "192.168.1.5", port: 50001),
                remote: NetworkEndpoint(host: "104.18.1.1", port: 443),
                interfaceName: "en0", state: .udp,
                bytesInPerSec: 4_000_000, bytesOutPerSec: 100_000,
                totalBytesIn: 4_000_000, totalBytesOut: 100_000,
                destinationOrg: "Cloudflare", destinationRegion: "CDN"
            ),
            SocketConnection(
                id: "c2", pid: 100, processName: "Google Chrome", proto: .tcp4,
                local: NetworkEndpoint(host: "192.168.1.5", port: 50002),
                remote: NetworkEndpoint(host: "52.94.1.1", port: 443),
                interfaceName: "en0", state: .established,
                bytesInPerSec: 1_500_000, bytesOutPerSec: 50_000,
                totalBytesIn: 1_500_000, totalBytesOut: 50_000,
                destinationOrg: "AWS", destinationRegion: "Cloud"
            ),
            SocketConnection(
                id: "c3", pid: 100, processName: "Google Chrome", proto: .tcp4,
                local: NetworkEndpoint(host: "192.168.1.5", port: 50003),
                remote: NetworkEndpoint(host: "151.101.1.1", port: 443),
                interfaceName: "en0", state: .established,
                bytesInPerSec: 120_000, bytesOutPerSec: 10_000,
                totalBytesIn: 120_000, totalBytesOut: 10_000,
                destinationOrg: "Fastly", destinationRegion: "CDN"
            )
        ]

        let proc = ProcessTrafficSummary(
            id: "Google Chrome",
            pids: [100],
            metadata: meta,
            bytesInPerSec: 5_620_000,
            bytesOutPerSec: 160_000,
            totalBytesIn: 5_620_000,
            totalBytesOut: 160_000,
            connections: conns
        )

        let snap = NetworkSnapshot(
            processes: [proc],
            totalBytesInPerSec: 5_620_000,
            totalBytesOutPerSec: 160_000
        )

        let graph = engine.buildGraph(from: snap, mode: .flow, filter: .activeOnly, searchText: "", focusedNodeID: nil)
        #expect(graph.sourceNodes.count == 1)
        #expect(graph.destinationNodes.count == 3)
        #expect(graph.destinationNodes.last?.isGroupOther == true)
        #expect(graph.edges.count == 3)
        #expect(graph.labeledEdges.count == 2)

        // Verify UDP local binding gets UDP label (not hardcoded TCP)
        let mdnsMeta = ProcessMetadata(pid: 484, rawName: "mDNSResponder", displayName: "mDNSResponder", groupName: "Bonjour / DNS")
        let udpConn = SocketConnection(
            id: "mdns-5353", pid: 484, processName: "mDNSResponder", proto: .udp4,
            local: NetworkEndpoint(host: "*", port: 5353),
            remote: NetworkEndpoint(host: "*", port: nil),
            interfaceName: "en0", state: .udp,
            bytesInPerSec: 500, bytesOutPerSec: 100,
            totalBytesIn: 500, totalBytesOut: 100,
            destinationOrg: "All Interfaces", destinationRegion: "Local"
        )
        let localSnap = NetworkSnapshot(
            processes: [
                ProcessTrafficSummary(
                    id: "Bonjour / DNS", pids: [484], metadata: mdnsMeta,
                    bytesInPerSec: 500, bytesOutPerSec: 100,
                    totalBytesIn: 500, totalBytesOut: 100,
                    connections: [udpConn]
                )
            ],
            totalBytesInPerSec: 500,
            totalBytesOutPerSec: 100
        )
        let localGraph = engine.buildGraph(from: localSnap, mode: .localPorts, filter: .all, searchText: "", focusedNodeID: nil)
        #expect(localGraph.edges.first?.label?.hasPrefix("UDP") == true)
    }

    @Test("ProcessExplainerService checks LocalKnowledgeBase before invoking LLM")
    func explainerPrefersCatalogFirst() async {
        let explainer = ProcessExplainerService()
        let node = FlowNode(
            id: "src:apsd",
            side: .source,
            title: "apsd",
            subtitle: "1.2 KB/s ↓",
            bytesInPerSec: 1200,
            bytesOutPerSec: 200
        )
        let result = await explainer.explain(node: node, process: nil)
        #expect(result != nil)
        #expect(result?.sourceBadge == "Local · Catalog")
    }

    @Test("SnapshotExporter writes valid JSON and CSV rows")
    func snapshotExportFormats() throws {
        let meta = ProcessMetadata(pid: 4821, rawName: "node", displayName: "node", groupName: "node")
        let conn = SocketConnection(
            id: "node-3000", pid: 4821, processName: "node", proto: .tcp4,
            local: NetworkEndpoint(host: "127.0.0.1", port: 3000),
            remote: NetworkEndpoint(host: "*", port: nil),
            interfaceName: "lo0", state: .listen,
            bytesInPerSec: 1200, bytesOutPerSec: 800,
            totalBytesIn: 12000, totalBytesOut: 8000,
            destinationOrg: "localhost", destinationRegion: "127.0.0.1"
        )
        let snap = NetworkSnapshot(
            processes: [
                ProcessTrafficSummary(
                    id: "node", pids: [4821], metadata: meta,
                    bytesInPerSec: 1200, bytesOutPerSec: 800,
                    totalBytesIn: 12000, totalBytesOut: 8000,
                    connections: [conn]
                )
            ],
            totalBytesInPerSec: 1200,
            totalBytesOutPerSec: 800
        )

        let jsonData = try SnapshotExporter.exportJSON(snap)
        #expect(jsonData.count > 50)

        let csv = SnapshotExporter.exportCSV(snap)
        #expect(csv.contains("timestamp,process,pid,protocol"))
        #expect(csv.contains("node,4821,tcp4,127.0.0.1:3000"))
    }

    @Test("LocalKnowledgeBase recognizes macOS daemons and common developer ports")
    func knowledgeBaseLookup() {
        let apsd = LocalKnowledgeBase.lookupProcess(name: "apsd")
        #expect(apsd != nil)
        #expect(apsd?.category == "macOS System")

        let port5432 = LocalKnowledgeBase.lookupPort(5432)
        #expect(port5432?.summary.contains("PostgreSQL") == true)
    }
}
