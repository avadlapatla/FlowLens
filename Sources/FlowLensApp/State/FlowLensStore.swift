import AppKit
import FlowLensCore
import Foundation
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class FlowLensStore {
    // Primary user controls (mutated via intent methods to avoid cascading didSet recomputations)
    private(set) var viewMode: ViewMode = .flow
    private(set) var filterPreset: FilterPreset = .activeOnly
    private(set) var isMockMode: Bool = false
    private(set) var isPaused: Bool = false
    private(set) var selectedNodeID: String?
    private(set) var focusedNodeID: String?
    private(set) var scrubIndex: Int?

    var searchText: String = "" {
        didSet {
            guard searchText != oldValue else { return }
            recomputeDerivedGraph()
        }
    }

    /// KeyPath-bindable projection for `TimelineScrubberView`'s Slider.
    var scrubPosition: Double {
        get {
            let maxIdx = max(0, snapshotHistory.count - 1)
            return Double(min(max(0, scrubIndex ?? maxIdx), maxIdx))
        }
        set {
            let maxIdx = max(0, snapshotHistory.count - 1)
            let clamped = min(max(0, Int(newValue.rounded())), maxIdx)
            guard scrubIndex != clamped else { return }
            scrubIndex = clamped
            recomputeDerivedGraph()
        }
    }

    // Cached derived state (narrow Equatable properties for minimal SwiftUI invalidation)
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

    // Narrow formatted strings for toolbar & menu bar status items
    private(set) var menuBarRateText: String = ""
    private(set) var displayedInRateText: String = "0 B/s"
    private(set) var displayedOutRateText: String = "0 B/s"
    private(set) var displayedListeningCount: Int = 0
    private(set) var displayedTimestamp: Date = Date()

    // Explainer state
    private(set) var explanation: ProcessExplanation?
    private(set) var isExplaining: Bool = false

    // Status feedback
    private(set) var exportMessage: String?

    private let layoutEngine = FlowGraphLayoutEngine(maxSourceNodes: 7, maxDestinationNodes: 6)
    private let explainerService = ProcessExplainerService()
    private let maxHistoryCount = 120
    private let maxTrackedProcessHistories = 128

    private var streamTask: Task<Void, Never>?
    private var explanationTask: Task<Void, Never>?
    private var bannerTask: Task<Void, Never>?
    private var perProcessHistory: [String: [ThroughputPoint]] = [:]

    private static let exportFilenameFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter
    }()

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
        cancelExplanation()
        bannerTask?.cancel()
        bannerTask = nil
    }

    func setViewMode(_ mode: ViewMode) {
        guard viewMode != mode else { return }
        viewMode = mode
        selectedNodeID = nil
        focusedNodeID = nil
        cancelExplanation()
        recomputeDerivedGraph()
    }

    func toggleMode() {
        setViewMode(viewMode == .flow ? .localPorts : .flow)
    }

    func setFilterPreset(_ preset: FilterPreset) {
        guard filterPreset != preset else { return }
        filterPreset = preset
        recomputeDerivedGraph()
    }

    func setMockMode(_ enabled: Bool) {
        guard isMockMode != enabled else { return }
        isMockMode = enabled
        restartStream()
    }

    func toggleMockMode() {
        setMockMode(!isMockMode)
    }

    func setPaused(_ paused: Bool) {
        guard isPaused != paused else { return }
        isPaused = paused
        if !paused {
            scrubIndex = nil
        } else if !snapshotHistory.isEmpty {
            scrubIndex = snapshotHistory.count - 1
        }
        recomputeDerivedGraph()
    }

    func togglePause() {
        setPaused(!isPaused)
    }

    func selectNode(_ id: String?) {
        if selectedNodeID == id {
            focusedNodeID = (focusedNodeID == id) ? nil : id
            recomputeDerivedGraph()
        } else {
            selectedNodeID = id
            focusedNodeID = id
            cancelExplanation()
            recomputeDerivedGraph()
        }
    }

    func clearFocus() {
        guard focusedNodeID != nil else { return }
        focusedNodeID = nil
        recomputeDerivedGraph()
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
        let stamp = Self.exportFilenameFormatter.string(from: snapshot.timestamp)

        switch format {
        case .json:
            panel.allowedContentTypes = [.json]
            panel.nameFieldStringValue = "flowlens-snapshot-\(stamp).json"
        case .csv:
            panel.allowedContentTypes = [.commaSeparatedText]
            panel.nameFieldStringValue = "flowlens-snapshot-\(stamp).csv"
        }

        // Async non-blocking save panel so MainActor & MenuBarExtra stay responsive
        panel.begin { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                do {
                    switch format {
                    case .json:
                        let data = try SnapshotExporter.exportJSON(snapshot)
                        try data.write(to: url, options: .atomic)
                    case .csv:
                        let csv = SnapshotExporter.exportCSV(snapshot)
                        try csv.write(to: url, atomically: true, encoding: .utf8)
                    }
                    self.showTransientBanner("Exported \(url.lastPathComponent)")
                } catch {
                    self.showTransientBanner("Export failed: \(error.localizedDescription)")
                }
            }
        }
    }

    enum ExportFormat {
        case json
        case csv
    }

    private func cancelExplanation() {
        explanationTask?.cancel()
        explanationTask = nil
        explanation = nil
        isExplaining = false
    }

    private func restartStream() {
        streamTask?.cancel()
        snapshotHistory.removeAll()
        globalSparkline.removeAll()
        perProcessHistory.removeAll()
        selectedNodeID = nil
        focusedNodeID = nil
        scrubIndex = nil
        cancelExplanation()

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
        guard !isPaused else { return }

        currentSnapshot = snapshot
        snapshotHistory.append(snapshot)
        if snapshotHistory.count > maxHistoryCount {
            snapshotHistory.removeFirst(snapshotHistory.count - maxHistoryCount)
        }

        let totalRate = snapshot.totalBytesInPerSec + snapshot.totalBytesOutPerSec
        menuBarRateText = totalRate >= 1024
            ? ByteRateFormatter.formatRate(snapshot.totalBytesInPerSec)
            : ""

        let point = ThroughputPoint(
            timestamp: snapshot.timestamp,
            bytesInPerSec: snapshot.totalBytesInPerSec,
            bytesOutPerSec: snapshot.totalBytesOutPerSec
        )
        globalSparkline.append(point)
        if globalSparkline.count > 40 {
            globalSparkline.removeFirst(globalSparkline.count - 40)
        }

        var activeProcessIDs = Set<String>()
        for proc in snapshot.processes {
            activeProcessIDs.insert(proc.id)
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

        // Bound per-process history map so exited processes do not leak memory
        if perProcessHistory.count > maxTrackedProcessHistories {
            perProcessHistory = perProcessHistory.filter { activeProcessIDs.contains($0.key) }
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
        displayedInRateText = ByteRateFormatter.formatRate(snap.totalBytesInPerSec)
        displayedOutRateText = ByteRateFormatter.formatRate(snap.totalBytesOutPerSec)
        displayedListeningCount = snap.listeningServiceCount
        displayedTimestamp = snap.timestamp

        let built = layoutEngine.buildGraph(
            from: snap,
            mode: viewMode,
            filter: filterPreset,
            searchText: searchText,
            focusedNodeID: focusedNodeID
        )
        graph = built

        if selectedNodeID == nil, let first = built.sourceNodes.first {
            selectedNodeID = first.id
        }
        recomputeSelectionState()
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
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled else { return }
            if self?.exportMessage == message {
                self?.exportMessage = nil
            }
        }
    }
}
