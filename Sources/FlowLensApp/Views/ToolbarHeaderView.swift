import FlowLensCore
import SwiftUI

struct ToolbarHeaderView: View {
    @Bindable var store: FlowLensStore

    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 9) {
                FlowLensPrismMark(size: 22)
                Text("FlowLens")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(FlowLensTheme.primaryText)
            }

            Spacer(minLength: 8)

            ToolbarModeSwitcher(
                selectedMode: store.viewMode,
                onSelect: { mode in
                    withAnimation(.spring(duration: 0.28, bounce: 0.15)) {
                        store.setViewMode(mode)
                    }
                }
            )

            Spacer(minLength: 8)

            ToolbarSearchField(text: $store.searchText)

            ToolbarFilterMenu(
                selectedPreset: store.filterPreset,
                onSelect: { store.setFilterPreset($0) }
            )

            Button {
                store.toggleMockMode()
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
            .help("Toggle between live macOS nettop traffic and simulated Mock mode (⌘M)")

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
            .accessibilityLabel(store.isPaused ? "Resume live stream" : "Pause live stream")
            .help(store.isPaused ? "Resume live capture (⌘P)" : "Pause and scrub history (⌘P)")

            ToolbarStatusPill(
                viewMode: store.viewMode,
                isPaused: store.isPaused,
                isMockMode: store.isMockMode,
                listeningCount: store.displayedListeningCount,
                inRateText: store.displayedInRateText,
                outRateText: store.displayedOutRateText
            )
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
}

private struct ToolbarModeSwitcher: View {
    let selectedMode: ViewMode
    let onSelect: (ViewMode) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ViewMode.allCases) { mode in
                Button {
                    onSelect(mode)
                } label: {
                    Text(mode.rawValue)
                        .font(.system(size: 12, weight: selectedMode == mode ? .semibold : .medium))
                        .foregroundStyle(selectedMode == mode ? FlowLensTheme.primaryText : FlowLensTheme.secondaryText)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selectedMode == mode ? Color.white.opacity(0.14) : Color.clear)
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
    }
}

private struct ToolbarSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(FlowLensTheme.secondaryText)
            TextField("Filter apps, ports, or hosts…", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(FlowLensTheme.primaryText)
            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(FlowLensTheme.secondaryText)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear filter")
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
    }
}

private struct ToolbarFilterMenu: View {
    let selectedPreset: FilterPreset
    let onSelect: (FilterPreset) -> Void

    var body: some View {
        Menu {
            ForEach(FilterPreset.allCases) { preset in
                Button {
                    onSelect(preset)
                } label: {
                    if selectedPreset == preset {
                        Label(preset.rawValue, systemImage: "checkmark")
                    } else {
                        Text(preset.rawValue)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(selectedPreset == .all ? FlowLensTheme.secondaryText : FlowLensTheme.downloadCyan)
                    .frame(width: 7, height: 7)
                Text(selectedPreset.rawValue)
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
    }
}

private struct ToolbarStatusPill: View {
    let viewMode: ViewMode
    let isPaused: Bool
    let isMockMode: Bool
    let listeningCount: Int
    let inRateText: String
    let outRateText: String

    var body: some View {
        HStack(spacing: 8) {
            if viewMode == .localPorts {
                Text("\(listeningCount) Listening · Local")
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(FlowLensTheme.secondaryText)
            } else {
                Text(isPaused ? "Paused" : (isMockMode ? "Sim" : "Live"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isPaused ? FlowLensTheme.uploadAmber : FlowLensTheme.secondaryText)
                Text("·")
                    .foregroundStyle(FlowLensTheme.tertiaryText)
                Text("\(inRateText) ↓")
                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(FlowLensTheme.downloadCyan)
                Text("\(outRateText) ↑")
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
