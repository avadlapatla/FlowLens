import FlowLensCore
import SwiftUI

struct ToolbarHeaderView: View {
    @Bindable var store: FlowLensStore

    var body: some View {
        HStack(spacing: 14) {
            // Brand Mark
            HStack(spacing: 9) {
                FlowLensPrismMark(size: 22)
                Text("FlowLens")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(FlowLensTheme.primaryText)
            }

            Spacer(minLength: 8)

            // Mode Segmented Pill ("Flow" | "Local Ports")
            HStack(spacing: 2) {
                ForEach(ViewMode.allCases) { mode in
                    Button {
                        withAnimation(.spring(duration: 0.28, bounce: 0.15)) {
                            store.viewMode = mode
                        }
                    } label: {
                        Text(mode.rawValue)
                            .font(.system(size: 12, weight: store.viewMode == mode ? .semibold : .medium))
                            .foregroundStyle(store.viewMode == mode ? FlowLensTheme.primaryText : FlowLensTheme.secondaryText)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 5)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(store.viewMode == mode ? Color.white.opacity(0.14) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(FlowLensTheme.cardSurface.opacity(0.9))
                    .overlay(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .stroke(FlowLensTheme.hairlineBorder, lineWidth: 1)
                    )
            )

            Spacer(minLength: 8)

            // Search Field
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FlowLensTheme.secondaryText)
                TextField("Filter apps, ports, or hosts…", text: $store.searchText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(FlowLensTheme.primaryText)
                if !store.searchText.isEmpty {
                    Button {
                        store.searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(FlowLensTheme.secondaryText)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(width: 205)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(FlowLensTheme.cardSurface.opacity(0.9))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(FlowLensTheme.hairlineBorder, lineWidth: 1)
                    )
            )

            // Filter Cycle Pill (Active Only / High Bandwidth / All)
            Menu {
                ForEach(FilterPreset.allCases) { preset in
                    Button {
                        store.filterPreset = preset
                    } label: {
                        if store.filterPreset == preset {
                            Label(preset.rawValue, systemImage: "checkmark")
                        } else {
                            Text(preset.rawValue)
                        }
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Circle()
                        .fill(store.filterPreset == .all ? FlowLensTheme.secondaryText : FlowLensTheme.downloadCyan)
                        .frame(width: 7, height: 7)
                    Text(store.filterPreset.rawValue)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(FlowLensTheme.primaryText)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(FlowLensTheme.cardSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(FlowLensTheme.hairlineBorder, lineWidth: 1)
                        )
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()

            // Mock vs Live Toggle
            Button {
                store.isMockMode.toggle()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: store.isMockMode ? "sparkles" : "waveform.path.ecg")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(store.isMockMode ? FlowLensTheme.uploadAmber : FlowLensTheme.listenGreen)
                    Text(store.isMockMode ? "Mock" : "Live")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(FlowLensTheme.primaryText)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(FlowLensTheme.cardSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(
                                    store.isMockMode
                                        ? FlowLensTheme.uploadAmber.opacity(0.45)
                                        : FlowLensTheme.hairlineBorder,
                                    lineWidth: 1
                                )
                        )
                )
            }
            .buttonStyle(.plain)
            .help("Toggle between real macOS nettop traffic and simulated Mock Data Mode (⌘M)")

            // Pause / Resume Button
            Button {
                store.togglePause()
            } label: {
                Image(systemName: store.isPaused ? "play.fill" : "pause.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(store.isPaused ? FlowLensTheme.uploadAmber : FlowLensTheme.primaryText)
                    .frame(width: 28, height: 26)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(FlowLensTheme.cardSurface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .stroke(
                                        store.isPaused ? FlowLensTheme.uploadAmber.opacity(0.6) : FlowLensTheme.hairlineBorder,
                                        lineWidth: 1
                                    )
                            )
                    )
            }
            .buttonStyle(.plain)
            .help(store.isPaused ? "Resume live capture (Space)" : "Pause & scrub history (Space)")

            // Live Throughput Summary Pill
            liveStatusPill
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(FlowLensTheme.panelSurface.opacity(0.95))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(FlowLensTheme.hairlineBorder)
                .frame(height: 1)
        }
    }

    @ViewBuilder
    private var liveStatusPill: some View {
        let snap = store.displayedSnapshot
        HStack(spacing: 8) {
            if store.viewMode == .localPorts {
                Text("\(snap.listeningServiceCount) Listening · Loopback Active")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(FlowLensTheme.secondaryText)
            } else {
                Text(store.isPaused ? "Paused" : (store.isMockMode ? "Sim" : "Live"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(store.isPaused ? FlowLensTheme.uploadAmber : FlowLensTheme.secondaryText)
                Text("·")
                    .foregroundStyle(FlowLensTheme.tertiaryText)
                Text("\(ByteRateFormatter.formatRate(snap.totalBytesInPerSec)) ↓")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(FlowLensTheme.downloadCyan)
                Text("\(ByteRateFormatter.formatRate(snap.totalBytesOutPerSec)) ↑")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(FlowLensTheme.uploadAmber)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(FlowLensTheme.cardSurface.opacity(0.85))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(FlowLensTheme.hairlineBorder, lineWidth: 1)
                )
        )
    }
}
