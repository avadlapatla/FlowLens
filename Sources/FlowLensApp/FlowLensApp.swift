import AppKit
import FlowLensCore
import SwiftUI

@main
struct FlowLensApp: App {
    @State private var store = FlowLensStore(startInMockMode: false)
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("FlowLens", id: "main") {
            MainWindowView(store: store)
                .frame(minWidth: 1020, minHeight: 620)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 740)
        .commands {
            CommandMenu("FlowLens") {
                Button("Toggle Flow / Local Ports") {
                    store.toggleMode()
                }
                .keyboardShortcut("d", modifiers: .command)

                Button(store.isPaused ? "Resume Live Stream" : "Pause & Scrub Snapshot") {
                    store.togglePause()
                }
                .keyboardShortcut("p", modifiers: .command)

                Button(store.isMockMode ? "Switch to Live macOS Traffic" : "Switch to Mock Data Mode") {
                    store.isMockMode.toggle()
                }
                .keyboardShortcut("m", modifiers: .command)

                Divider()

                Button("Export Snapshot as JSON…") {
                    store.exportCurrentSnapshot(format: .json)
                }
                .keyboardShortcut("e", modifiers: [.command, .shift])

                Button("Export Snapshot as CSV…") {
                    store.exportCurrentSnapshot(format: .csv)
                }
            }
        }

        MenuBarExtra {
            MenuBarPopoverView(store: store) {
                NSApplication.shared.activate(ignoringOtherApps: true)
                openWindow(id: "main")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "waveform.path.ecg")
                if store.currentSnapshot.totalBytesInPerSec + store.currentSnapshot.totalBytesOutPerSec >= 1024 {
                    Text(ByteRateFormatter.formatRate(store.currentSnapshot.totalBytesInPerSec))
                        .monospacedDigit()
                }
            }
        }
        .menuBarExtraStyle(.window)
    }
}
