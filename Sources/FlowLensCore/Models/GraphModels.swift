import Foundation

public enum ViewMode: String, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case flow = "Flow"
    case localPorts = "Local Ports"

    public var id: String { rawValue }
}

public enum FilterPreset: String, Sendable, Equatable, Hashable, CaseIterable, Identifiable {
    case activeOnly = "Active Only"
    case all = "All Traffic"
    case highBandwidth = "High Bandwidth"

    public var id: String { rawValue }
}

public enum GraphNodeSide: String, Sendable, Equatable, Hashable {
    case source
    case destination
}

public enum FlowDirection: String, Sendable, Equatable, Hashable {
    case download
    case upload
    case balanced
}

public struct FlowNode: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let side: GraphNodeSide
    public let title: String
    public let subtitle: String
    public let secondaryBadge: String?
    public let pid: Int32?
    public let bundleIdentifier: String?
    public let executablePath: String?
    public let iconSymbol: String
    public let bytesInPerSec: Double
    public let bytesOutPerSec: Double
    public let totalBytesIn: UInt64
    public let totalBytesOut: UInt64
    public let connectionCount: Int
    public let isListening: Bool
    public let isGroupOther: Bool
    public let normalizedY: Double
    public let relatedProcessIDs: [String]
    public let relatedConnections: [SocketConnection]

    public init(
        id: String,
        side: GraphNodeSide,
        title: String,
        subtitle: String,
        secondaryBadge: String? = nil,
        pid: Int32? = nil,
        bundleIdentifier: String? = nil,
        executablePath: String? = nil,
        iconSymbol: String = "app.fill",
        bytesInPerSec: Double,
        bytesOutPerSec: Double,
        totalBytesIn: UInt64 = 0,
        totalBytesOut: UInt64 = 0,
        connectionCount: Int = 0,
        isListening: Bool = false,
        isGroupOther: Bool = false,
        normalizedY: Double = 0.5,
        relatedProcessIDs: [String] = [],
        relatedConnections: [SocketConnection] = []
    ) {
        self.id = id
        self.side = side
        self.title = title
        self.subtitle = subtitle
        self.secondaryBadge = secondaryBadge
        self.pid = pid
        self.bundleIdentifier = bundleIdentifier
        self.executablePath = executablePath
        self.iconSymbol = iconSymbol
        self.bytesInPerSec = bytesInPerSec
        self.bytesOutPerSec = bytesOutPerSec
        self.totalBytesIn = totalBytesIn
        self.totalBytesOut = totalBytesOut
        self.connectionCount = connectionCount
        self.isListening = isListening
        self.isGroupOther = isGroupOther
        self.normalizedY = normalizedY
        self.relatedProcessIDs = relatedProcessIDs
        self.relatedConnections = relatedConnections
    }

    public var totalBytesPerSec: Double {
        bytesInPerSec + bytesOutPerSec
    }

    public var dominantDirection: FlowDirection {
        if bytesOutPerSec > bytesInPerSec * 1.25 && bytesOutPerSec > 0 {
            return .upload
        } else if bytesInPerSec >= bytesOutPerSec && bytesInPerSec > 0 {
            return .download
        } else {
            return .balanced
        }
    }
}

public struct FlowEdge: Identifiable, Sendable, Equatable, Hashable {
    public let id: String
    public let sourceID: String
    public let destinationID: String
    public let bytesInPerSec: Double
    public let bytesOutPerSec: Double
    public let connectionCount: Int
    public let label: String?
    public let normalizedWeight: Double
    public let direction: FlowDirection

    public init(
        id: String,
        sourceID: String,
        destinationID: String,
        bytesInPerSec: Double,
        bytesOutPerSec: Double,
        connectionCount: Int,
        label: String? = nil,
        normalizedWeight: Double,
        direction: FlowDirection
    ) {
        self.id = id
        self.sourceID = sourceID
        self.destinationID = destinationID
        self.bytesInPerSec = bytesInPerSec
        self.bytesOutPerSec = bytesOutPerSec
        self.connectionCount = connectionCount
        self.label = label
        self.normalizedWeight = normalizedWeight
        self.direction = direction
    }

    public var totalBytesPerSec: Double {
        bytesInPerSec + bytesOutPerSec
    }
}

public struct FlowGraph: Sendable, Equatable {
    public let sourceNodes: [FlowNode]
    public let destinationNodes: [FlowNode]
    public let edges: [FlowEdge]
    public let labeledEdges: [FlowEdge]
    public let hiddenIdleCount: Int
    public let focusedNodeID: String?

    public init(
        sourceNodes: [FlowNode] = [],
        destinationNodes: [FlowNode] = [],
        edges: [FlowEdge] = [],
        hiddenIdleCount: Int = 0,
        focusedNodeID: String? = nil
    ) {
        self.sourceNodes = sourceNodes
        self.destinationNodes = destinationNodes
        self.edges = edges
        self.labeledEdges = edges.filter { $0.label != nil }
        self.hiddenIdleCount = hiddenIdleCount
        self.focusedNodeID = focusedNodeID
    }

    public func node(withID id: String?) -> FlowNode? {
        guard let id else { return nil }
        return sourceNodes.first(where: { $0.id == id })
            ?? destinationNodes.first(where: { $0.id == id })
    }
}
