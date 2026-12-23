import AppKit
import FlowLensCore
import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class FlowLensStore {
    // Primary user controls (Equatable stored properties for narrow observation)
    var viewMode: ViewMode = .flow {
        didSet {
            guard viewMode != oldValue else { return }
            selectedNodeID = nil
            focusedNodeID = nil
            explanation = nil
            recomputeDerivedGraph()
        }
    }

    var filterPreset: FilterPreset = .activeOnly {
        didSet {
            guard filterPreset != oldValue else { return }
            recomputeDerivedGraph()
        }
    }

    var searchText: String = "" {
        didSet {
            guard searchText != oldValue else { return }
            recomputeDerivedGraph()
        }
    }

    var isMockMode: Bool = false {
        didSet {
            guard isMockMode != oldValue else { return }
            restartStream()
        }
    }

    var isPaused: Bool = false {
        didSet {
            guard isPaused != oldValue else { return }
            if !isPaused {
                scrubIndex = nil
                recomputeDerivedGraph()
            } else if !snapshotHistory.isEmpty {
                scrubIndex = snapshotHistory.count - 1
            }
        }
    }

    var selectedNodeID: String? {
        didSet {
            guard selectedNodeID != oldValue else { return }
            explanation = nil
            explanationTask?.cancel()
            recomputeSelectionState()
        }
    }

    var focusedNodeID: String? {
        didSet {
            guard focusedNodeID != oldValue else { return }
            recomputeDerivedGraph()
        }
    }

    var scrubIndex: Int? {
        didSet {
            guard scrubIndex != oldValue else { return }
            recomputeDerivedGraph()
        }
    }

    // Cached derived state (prevents transitive collection invalidations)
    private(set) var currentSnapshot: NetworkSnapshot = NetworkSnapshot(
        processes: [],
        totalBytesInPerSec: 0,
        totalBytesOutPerSec: 0
    )
    private(set) var snapshotHistory: [NetworkSnapshot] = []
    private(set) var globalSparkline: [ThroughputPoint] = []
    private(set) var selectedSparkline: [ThroughputPoint] = []
    private(set) var graph: FlowGraph = FlowGraph()
    private(set) var selectedNode: FlowNode?
    private(set) var selectedProcess: ProcessTrafficSummary?
    private(set) var topActiveProcesses: [ProcessTrafficSummary] = []

    // Explainer state
    private(set) var explanation: ProcessExplanation?
    private(set) var isExplaining: Bool = false

    // Status feedback
    private(set) var exportMessage: String?

    private let layoutEngine = FlowGraphLayoutEngine(maxSourceNodes: 7, maxDestinationNodes: 6)
    private let explainerService = ProcessExplainerService()
    private let maxHistoryCount = 120
    private var streamTask: Task<Void, Never>?
    private var explanationTask: Task<Void, Never>?
    private var perProcessHistory: [String: [ThroughputPoint]] = [:]

    init(startInMockMode: Bool = false) {
        self.isMockMode = startInMockMode
    }

    var displayedSnapshot: NetworkSnapshot {
        if isPaused, let idx = scrubIndex, snapshotHistory.indices.contains(idx) {
            return snapshotHistory[idx]
        }
        return currentSnapshot
    }

    func start() {
        guard streamTask == nil else { return }
        restartStream()
    }

    func stop() {
        streamTask?.cancel()
        streamTask = nil
        explanationTask?.cancel()
        explanationTask = nil
        isExplaining = false
    }

    func togglePause() {
        isPaused.toggle()
    }

    func toggleMode() {
        viewMode = (viewMode == .flow) ? .localPorts : .flow
    }

    func selectNode(_ id: String?) {
        if selectedNodeID == id {
            // Clicking an already-selected node toggles Focus Mode
            focusedNodeID = (focusedNodeID == id) ? nil : id
        } else {
            selectedNodeID = id
            focusedNodeID = id
        }
    }

    func clearFocus() {
        focusedNodeID = nil
    }

    func requestExplanation() {
        guard let node = selectedNode else { return }
        explanationTask?.cancel()
        isExplaining = true
        let proc = selectedProcess

        explanationTask = Task { [weak self] in
            guard let self else { return }
            let result = await self.explainerService.explain(node: node, process: proc)
            guard !Task.isCancelled else { return }
            self.explanation = result
            self.isExplaining = false
        }
    }

    func openLocalPortInBrowser(_ port: Int) {
        guard let url = URL(string: "http://localhost:\(port)") else { return }
        NSWorkspace.shared.open(url)
    }

    func copyLocalURL(_ port: Int) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString("http://localhost:\(port)", forType: .string)
        showTransientBanner("Copied http://localhost:\(port)")
    }

    func exportCurrentSnapshot(format: ExportFormat) {
        let snapshot = displayedSnapshot
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: snapshot.timestamp)

        switch format {
        case .json:
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "flowlens-snapshot-\(stamp).json"
        case .csv:
            panel.allowedContentTypes = [.commaSeparatedText]
            panel.nameFieldStringValue = "flowlens-snapshot-\(stamp).csv"
        }

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            switch format {
            case .json:
                let data = try SnapshotExporter.exportJSON(snapshot)
                try data.write(to: url, options: .atomic)
            case .csv:
                let csv = SnapshotExporter.exportCSV(snapshot)
                try csv.write(to: url, atomically: true, encoding: .utf8)
            }
            showTransientBanner("Exported \(url.lastPathComponent)")
        } catch {
            showTransientBanner("Export failed: \(error.localizedDescription)")
        }
    }

    enum ExportFormat {
        case json
        case csv
    }

    private func restartStream() {
        streamTask?.cancel()
        snapshotHistory.removeAll()
        globalSparkline.removeAll()
        perProcessHistory.removeAll()
        selectedNodeID = nil
        focusedNodeID = nil
        scrubIndex = nil
        explanation = nil

        let service: any NetworkStreamProtocol = isMockMode
            ? MockNetworkStreamService(intervalSeconds: 1.5)
            : NetTopStreamService(intervalSeconds: 2.0)

        streamTask = Task { [weak self] in
            for await snapshot in service.snapshots() {
                guard !Task.isCancelled, let self else { break }
                self.ingest(snapshot)
            }
        }
    }

    private func ingest(_ snapshot: NetworkSnapshot) {
        // Record history even while paused? Freeze display & ring buffer while paused so spikes stay intact.
        guard !isPaused else { return }

        currentSnapshot = snapshot
        snapshotHistory.append(snapshot)
        if snapshotHistory.count > maxHistoryCount {
            snapshotHistory.removeFirst(snapshotHistory.count - maxHistoryCount)
        }

        let point = ThroughputPoint(
            timestamp: snapshot.timestamp,
            bytesInPerSec: snapshot.totalBytesInPerSec,
            bytesOutPerSec: snapshot.totalBytesOutPerSec
        )
        globalSparkline.append(point)
        if globalSparkline.count > 40 {
            globalSparkline.removeFirst(globalSparkline.count - 40)
        }

        for proc in snapshot.processes {
            var list = perProcessHistory[proc.id, default: []]
            list.append(
                ThroughputPoint(
                    timestamp: snapshot.timestamp,
                    bytesInPerSec: proc.bytesInPerSec,
                    bytesOutPerSec: proc.bytesOutPerSec
                )
            )
            if list.count > 36 {
                list.removeFirst(list.count - 36)
            }
            perProcessHistory[proc.id] = list
        }

        topActiveProcesses = Array(
            snapshot.processes
                .filter { $0.totalBytesPerSec > 0 }
                .prefix(5)
        )

        recomputeDerivedGraph()
    }

    private func recomputeDerivedGraph() {
        let snap = displayedSnapshot
        let built = layoutEngine.buildGraph(
            from: snap,
            mode: viewMode,
            filter: filterPreset,
            searchText: searchText,
            focusedNodeID: focusedNodeID
        )
        graph = built

        // Auto-select the top source node on first arrival so the Inspector feels alive immediately
        if selectedNodeID == nil, let first = built.sourceNodes.first {
            selectedNodeID = first.id
        } else {
            recomputeSelectionState()
        }
    }

    private func recomputeSelectionState() {
        let node = graph.node(withID: selectedNodeID)
        selectedNode = node

        if let node, let procID = node.relatedProcessIDs.first, node.side == .source {
            selectedProcess = displayedSnapshot.processes.first(where: { $0.id == procID })
            selectedSparkline = perProcessHistory[procID] ?? []
        } else {
            selectedProcess = nil
            selectedSparkline = globalSparkline
        }
    }

    private func showTransientBanner(_ message: String) {
        exportMessage = message
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if self?.exportMessage == message {
                self?.exportMessage = nil
            }
        }
    }
}
