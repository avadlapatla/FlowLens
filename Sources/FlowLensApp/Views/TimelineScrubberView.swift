import FlowLensCore
import SwiftUI

struct TimelineScrubberView: View {
    @Bindable var store: FlowLensStore

    var body: some View {
        let count = store.snapshotHistory.count
        if count > 1 {
            let currentIdx = store.scrubIndex ?? (count - 1)
            let snap = store.snapshotHistory[min(max(0, currentIdx), count - 1)]

            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(FlowLensTheme.uploadAmber)
                        .frame(width: 7, height: 7)
                    Text("Snapshot Scrubber")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(FlowLensTheme.primaryText)
                }

                Slider(
                    value: Binding(
                        get: { Double(currentIdx) },
                        set: { store.scrubIndex = Int($0.rounded()) }
                    ),
                    in: 0...Double(count - 1),
                    step: 1
                )
                .tint(FlowLensTheme.downloadCyan)
                .frame(maxWidth: 280)

                Text(snap.timestamp, format: .dateTime.hour().minute().second())
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(FlowLensTheme.secondaryText)

                Button("Resume Live") {
                    store.isPaused = false
                }
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundStyle(FlowLensTheme.downloadCyan)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule()
                        .fill(FlowLensTheme.downloadCyan.opacity(0.14))
                        .overlay(Capsule().stroke(FlowLensTheme.downloadCyan.opacity(0.35), lineWidth: 1))
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(
                Capsule()
                    .fill(FlowLensTheme.panelSurface.opacity(0.94))
                    .overlay(Capsule().stroke(FlowLensTheme.specularHighlight, lineWidth: 1))
                    .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
            )
        }
    }
}
