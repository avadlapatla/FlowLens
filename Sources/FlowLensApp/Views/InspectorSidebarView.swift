import FlowLensCore
import SwiftUI

struct InspectorSidebarView: View {
    let node: FlowNode?
    let process: ProcessTrafficSummary?
    let sparkline: [ThroughputPoint]
    let explanation: ProcessExplanation?
    let isExplaining: Bool
    let exportMessage: String?
    let onExplain: () -> Void
    let onOpenPort: (Int) -> Void
    let onCopyPortURL: (Int) -> Void
    let onExportJSON: () -> Void
    let onExportCSV: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                if let node {
                    VStack(alignment: .leading, spacing: 14) {
                        headerSection(node: node)
                        throughputCard(node: node)

                        if let ports = process?.listeningPorts, !ports.isEmpty {
                            localPortActionsCard(ports: ports)
                        }

                        connectionsCard(node: node)
                        explanationCard(node: node)
                    }
                    .padding(16)
                } else {
                    emptyInspectorState
                }
            }

            // Bottom Snapshot Export Bar
            VStack(spacing: 8) {
                if let exportMessage {
                    Text(exportMessage)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(FlowLensTheme.listenGreen)
                }

                HStack(spacing: 10) {
                    Button {
                        onExportJSON()
                    } label: {
                        Text("Export JSON")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(FlowLensTheme.primaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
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

                    Button {
                        onExportCSV()
                    } label: {
                        Text("Export CSV")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(FlowLensTheme.primaryText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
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
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(FlowLensTheme.panelSurface)
            .overlay(alignment: .top) {
                Rectangle().fill(FlowLensTheme.hairlineBorder).frame(height: 1)
            }
        }
        .frame(width: 318)
        .background(FlowLensTheme.panelSurface.opacity(0.96))
        .overlay(alignment: .leading) {
            Rectangle().fill(FlowLensTheme.hairlineBorder).frame(width: 1)
        }
    }

    private func headerSection(node: FlowNode) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Group {
                if node.side == .source,
                   let img = AppIconCache.shared.icon(bundleIdentifier: node.bundleIdentifier, executablePath: node.executablePath) {
                    Image(nsImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 40, height: 40)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(FlowLensTheme.downloadCyan.opacity(0.16))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(FlowLensTheme.downloadCyan.opacity(0.35), lineWidth: 1)
                            )
                        Image(systemName: node.iconSymbol)
                            .font(.system(size: 18, weight: .semibold))
                            .foregroundStyle(FlowLensTheme.downloadCyan)
                    }
                    .frame(width: 40, height: 40)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(node.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(FlowLensTheme.primaryText)
                    .lineLimit(2)

                if let signing = process?.metadata.signingIdentity {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.seal.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(FlowLensTheme.listenGreen)
                        Text(signing)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(FlowLensTheme.listenGreen)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        Capsule().fill(FlowLensTheme.listenGreen.opacity(0.13))
                    )
                } else if let pid = node.pid {
                    Text("PID \(pid)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(FlowLensTheme.secondaryText)
                }

                if let cwd = process?.metadata.shortWorkingDirectory {
                    Text(cwd)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(FlowLensTheme.secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else if let exec = process?.metadata.executablePath {
                    Text(exec)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(FlowLensTheme.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
        }
    }

    private func throughputCard(node: FlowNode) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(node.isListening ? "Live Loopback Throughput" : "Live Throughput")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(FlowLensTheme.secondaryText)

            HStack(alignment: .center, spacing: 12) {
                SparklineView(points: sparkline, height: 68)
                    .frame(maxWidth: .infinity)

                VStack(alignment: .trailing, spacing: 5) {
                    Text("\(ByteRateFormatter.formatRate(node.bytesInPerSec)) ↓")
                        .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(FlowLensTheme.downloadCyan)

                    Text("\(ByteRateFormatter.formatRate(node.bytesOutPerSec)) ↑")
                        .font(.system(size: 13.5, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(FlowLensTheme.uploadAmber)

                    Text("Session: \(ByteRateFormatter.formatTotalBytes(node.totalBytesIn + node.totalBytesOut))")
                        .font(.system(size: 10.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(FlowLensTheme.secondaryText)
                        .padding(.top, 2)
                }
            }
        }
        .padding(12)
        .background(cardBackground)
    }

    private func localPortActionsCard(ports: [Int]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Local Ports")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(FlowLensTheme.secondaryText)

            ForEach(ports.prefix(3), id: \.self) { port in
                HStack(spacing: 8) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(FlowLensTheme.listenGreen)
                            .frame(width: 6, height: 6)
                        Text(":\(port)")
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            .foregroundStyle(FlowLensTheme.primaryText)
                    }

                    Spacer()

                    Button("Open") {
                        onOpenPort(port)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FlowLensTheme.downloadCyan)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(FlowLensTheme.downloadCyan.opacity(0.14))
                    )

                    Button("Copy URL") {
                        onCopyPortURL(port)
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(FlowLensTheme.secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.white.opacity(0.06))
                    )
                }
            }
        }
        .padding(12)
        .background(cardBackground)
    }

    private func connectionsCard(node: FlowNode) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(node.isListening ? "Active Sockets" : "Active Connections")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(FlowLensTheme.secondaryText)
                Spacer()
                Text("\(node.relatedConnections.count)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(FlowLensTheme.tertiaryText)
            }

            if node.relatedConnections.isEmpty {
                Text("No individual sockets reported in this interval.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(FlowLensTheme.tertiaryText)
            } else {
                VStack(spacing: 7) {
                    ForEach(node.relatedConnections.prefix(6)) { conn in
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 1.5) {
                                Text(connectionPrimaryLabel(conn))
                                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(FlowLensTheme.primaryText)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text("\(conn.proto.displayName) · \(conn.interfaceName.isEmpty ? "local" : conn.interfaceName)")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(FlowLensTheme.tertiaryText)
                            }
                            Spacer()
                            if conn.totalBytesPerSec > 0 {
                                Text(ByteRateFormatter.formatRate(conn.totalBytesPerSec))
                                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(FlowLensTheme.downloadCyan)
                            } else {
                                Text(conn.state.shortBadge)
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(conn.isListening ? FlowLensTheme.listenGreen : FlowLensTheme.secondaryText)
                            }
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(cardBackground)
    }

    private func explanationCard(node: FlowNode) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("On-Device Explanation", systemImage: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(FlowLensTheme.primaryText)
                Spacer()
                if isExplaining {
                    ProgressView()
                        .controlSize(.small)
                }
            }

            if let explanation {
                Text(explanation.summary)
                    .font(.system(size: 12.5))
                    .foregroundStyle(FlowLensTheme.primaryText.opacity(0.92))
                    .fixedSize(horizontal: false, vertical: true)
                    .lineSpacing(2)

                HStack(spacing: 6) {
                    Text(explanation.sourceBadge)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(FlowLensTheme.secondaryText)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.07))
                        )
                    Text(explanation.category)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(FlowLensTheme.downloadCyan)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule()
                                .fill(FlowLensTheme.downloadCyan.opacity(0.12))
                        )
                }
            } else {
                Text("View a short summary of what \(node.title) does using local process info.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(FlowLensTheme.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)

                Button {
                    onExplain()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 11, weight: .semibold))
                        Text("Explain \(node.title)")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(FlowLensTheme.primaryText)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.white.opacity(0.08))
                    )
                }
                .buttonStyle(.plain)
                .disabled(isExplaining)
            }
        }
        .padding(13)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(FlowLensTheme.cardSurface.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(FlowLensTheme.iridescentBorder, lineWidth: 1.1)
                )
        )
    }

    private var emptyInspectorState: some View {
        VStack(spacing: 10) {
            Image(systemName: "cursorarrow.click.2")
                .font(.system(size: 24))
                .foregroundStyle(FlowLensTheme.secondaryText)
            Text("Inspect Any Node")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(FlowLensTheme.primaryText)
            Text("Click an app, local port, or destination on the canvas to inspect live throughput, sockets, and an on-device explanation.")
                .font(.system(size: 12))
                .foregroundStyle(FlowLensTheme.secondaryText)
                .multilineTextAlignment(.center)
        }
        .padding(28)
        .frame(maxWidth: .infinity, minHeight: 360)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(FlowLensTheme.cardSurface.opacity(0.88))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(FlowLensTheme.hairlineBorder, lineWidth: 1)
            )
    }

    private func connectionPrimaryLabel(_ conn: SocketConnection) -> String {
        if conn.isListening {
            return conn.local.formatted
        }
        if let host = conn.reverseHostname, !host.isEmpty {
            if let port = conn.remote.port {
                return "\(host) · \(port)"
            }
            return host
        }
        if !conn.remote.isWildcard {
            return conn.remote.formatted
        }
        return conn.local.formatted
    }
}
