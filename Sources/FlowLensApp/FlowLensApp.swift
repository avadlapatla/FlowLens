import AppKit
import FlowLensCore
import SwiftUI

@MainActor
final class FlowLensAppDelegate: NSObject, NSApplicationDelegate {
    var onTerminate: (() -> Void)?

    func applicationWillTerminate(_ notification: Notification) {
        onTerminate?()
    }
}

@main
struct FlowLensApp: App {
    @NSApplicationDelegateAdaptor(FlowLensAppDelegate.self) private var appDelegate
    @State private var store = FlowLensStore(startInMockMode: false)
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window("FlowLens", id: "main") {
            MainWindowView(store: store)
                .frame(minWidth: 1020, minHeight: 620)
                .onAppear {
                    appDelegate.onTerminate = { [store] in
                        store.stop()
                    }
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1240, height: 740)
        .commands {
            CommandMenu("FlowLens") {
                Button("Open FlowLens Canvas") {
                    NSApplication.shared.activate(ignoringOtherApps: true)
                    openWindow(id: "main")
                }
                .keyboardShortcut("o", modifiers: .command)

                Divider()

                Button("Toggle Flow / Local Ports") {
                    store.toggleMode()
                }
                .keyboardShortcut("d", modifiers: .command)

                Button(store.isPaused ? "Resume Live Stream" : "Pause & Scrub Snapshot") {
                    store.togglePause()
                }
                .keyboardShortcut("p", modifiers: .command)

                Button(store.isMockMode ? "Switch to Live macOS Traffic" : "Switch to Mock Data Mode") {
                    store.toggleMockMode()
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
            MenuBarLabelView(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Isolated leaf view so status bar updates observe only the narrow formatted rate string.
private struct MenuBarLabelView: View {
    let store: FlowLensStore

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "waveform.path.ecg")
            if !store.menuBarRateText.isEmpty {
                Text(store.menuBarRateText)
                    .monospacedDigit()
            }
        }
    }
}
