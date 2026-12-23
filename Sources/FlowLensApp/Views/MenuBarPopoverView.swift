import AppKit
import FlowLensCore
import SwiftUI

struct MenuBarPopoverView: View {
    @Bindable var store: FlowLensStore
    let onOpenMainWindow: () -> Void

    var body: some View {
        let snap = store.displayedSnapshot
        let maxAppRate = max(1024.0, store.topActiveProcesses.first?.totalBytesPerSec ?? 1024.0)

        VStack(alignment: .leading, spacing: 14) {
            // Header
            HStack {
                HStack(spacing: 8) {
                    FlowLensPrismMark(size: 20)
                    Text("FlowLens")
                        .font(.system(size: 13.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(FlowLensTheme.primaryText)
                }

                Spacer()

                HStack(spacing: 5) {
                    Circle()
                        .fill(store.isPaused ? FlowLensTheme.uploadAmber : FlowLensTheme.listenGreen)
                        .frame(width: 6.5, height: 6.5)
                    Text(store.isPaused ? "Paused" : (store.isMockMode ? "Mock" : "Live"))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(FlowLensTheme.secondaryText)
                }

                Button {
                    store.togglePause()
                } label: {
                    Image(systemName: store.isPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(FlowLensTheme.primaryText)
                        .frame(width: 24, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(FlowLensTheme.cardSurface)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .stroke(FlowLensTheme.hairlineBorder, lineWidth: 1)
                                )
                        )
                }
                .buttonStyle(.plain)
            }

            // Hero Speed Strip + Sparkline
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 14) {
                    Text("\(ByteRateFormatter.formatRate(snap.totalBytesInPerSec)) ↓")
                        .font(.system(size: 17, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(FlowLensTheme.downloadCyan)

                    Text("\(ByteRateFormatter.formatRate(snap.totalBytesOutPerSec)) ↑")
                        .font(.system(size: 17, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(FlowLensTheme.uploadAmber)
                }

                SparklineView(points: store.globalSparkline, height: 74)
            }

            Divider().overlay(FlowLensTheme.hairlineBorder)

            // Top Active Apps
            VStack(alignment: .leading, spacing: 9) {
                Text("TOP ACTIVE APPS")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.9)
                    .foregroundStyle(FlowLensTheme.secondaryText)

                if store.topActiveProcesses.isEmpty {
                    Text("No active transfers right now.")
                        .font(.system(size: 12))
                        .foregroundStyle(FlowLensTheme.tertiaryText)
                        .padding(.vertical, 6)
                } else {
                    ForEach(store.topActiveProcesses.prefix(4)) { proc in
                        let isUploadHeavy = proc.bytesOutPerSec > proc.bytesInPerSec * 1.25
                        let accent = isUploadHeavy ? FlowLensTheme.uploadAmber : FlowLensTheme.downloadCyan
                        let fillRatio = min(1.0, max(0.08, proc.totalBytesPerSec / maxAppRate))

                        HStack(spacing: 9) {
                            processIcon(proc)

                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text(proc.metadata.groupName)
                                        .font(.system(size: 12.5, weight: .medium))
                                        .foregroundStyle(FlowLensTheme.primaryText)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(
                                        isUploadHeavy
                                            ? "\(ByteRateFormatter.formatRate(proc.bytesOutPerSec)) ↑"
                                            : "\(ByteRateFormatter.formatRate(proc.bytesInPerSec)) ↓"
                                    )
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(accent)
                                }

                                GeometryReader { barGeo in
                                    ZStack(alignment: .leading) {
                                        Capsule()
                                            .fill(Color.white.opacity(0.08))
                                        Capsule()
                                            .fill(accent)
                                            .frame(width: max(8, barGeo.size.width * fillRatio))
                                            .shadow(color: accent.opacity(0.55), radius: 4)
                                    }
                                }
                                .frame(height: 4)
                            }
                        }
                    }
                }
            }

            // Footer CTA
            Button {
                onOpenMainWindow()
            } label: {
                HStack {
                    Text("Open FlowLens Canvas")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(FlowLensTheme.primaryText)
                    Spacer()
                    Text("⌘O")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(FlowLensTheme.secondaryText)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(FlowLensTheme.cardSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(FlowLensTheme.hairlineBorder, lineWidth: 1)
                        )
                )
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(width: 310)
        .background(FlowLensTheme.panelSurface)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func processIcon(_ proc: ProcessTrafficSummary) -> some View {
        if let img = AppIconCache.shared.icon(
            bundleIdentifier: proc.metadata.bundleIdentifier,
            executablePath: proc.metadata.executablePath
        ) {
            Image(nsImage: img)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 24, height: 24)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(FlowLensTheme.downloadCyan.opacity(0.15))
                Image(systemName: proc.metadata.iconSymbolFallback)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(FlowLensTheme.downloadCyan)
            }
            .frame(width: 24, height: 24)
        }
    }
}
