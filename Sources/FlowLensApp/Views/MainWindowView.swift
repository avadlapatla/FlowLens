import FlowLensCore
import SwiftUI

struct MainWindowView: View {
    @Bindable var store: FlowLensStore

    var body: some View {
        VStack(spacing: 0) {
            ToolbarHeaderView(store: store)

            HStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    FlowCanvasView(
                        graph: store.graph,
                        viewMode: store.viewMode,
                        selectedNodeID: store.selectedNodeID,
                        focusedNodeID: store.focusedNodeID,
                        isPaused: store.isPaused,
                        onSelectNode: { store.selectNode($0) },
                        onClearFocus: { store.clearFocus() }
                    )

                    if store.isPaused {
                        TimelineScrubberView(store: store)
                            .padding(.bottom, 16)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.spring(duration: 0.28, bounce: 0.12), value: store.isPaused)

                InspectorSidebarView(
                    node: store.selectedNode,
                    process: store.selectedProcess,
                    sparkline: store.selectedSparkline,
                    explanation: store.explanation,
                    isExplaining: store.isExplaining,
                    exportMessage: store.exportMessage,
                    onExplain: { store.requestExplanation() },
                    onOpenPort: { store.openLocalPortInBrowser($0) },
                    onCopyPortURL: { store.copyLocalURL($0) },
                    onExportJSON: { store.exportCurrentSnapshot(format: .json) },
                    onExportCSV: { store.exportCurrentSnapshot(format: .csv) }
                )
            }
        }
        .background(FlowLensTheme.canvasBackground)
        .preferredColorScheme(.dark)
        .onAppear {
            store.start()
        }
    }
}
