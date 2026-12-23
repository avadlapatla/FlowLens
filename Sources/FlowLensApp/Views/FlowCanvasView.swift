import FlowLensCore
import SwiftUI

struct FlowCanvasView: View {
    let graph: FlowGraph
    let viewMode: ViewMode
    let selectedNodeID: String?
    let focusedNodeID: String?
    let isPaused: Bool
    let onSelectNode: (String?) -> Void
    let onClearFocus: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.controlActiveState) private var controlActiveState

    @State private var hoveredNodeID: String?
    @State private var baseZoomScale: CGFloat = 1.0
    @State private var zoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var dragStartOffset: CGSize = .zero

    private let sourceColumnWidth: CGFloat = 216
    private let destColumnWidth: CGFloat = 216
    private let nodeHeight: CGFloat = 62

    private var shouldPauseRibbonAnimation: Bool {
        isPaused
            || reduceMotion
            || controlActiveState == .inactive
            || graph.edges.isEmpty
    }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let horizontalInset = max(28, size.width * 0.045)
            let topInset: CGFloat = 46
            let bottomInset: CGFloat = 34
            let usableHeight = max(240, size.height - topInset - bottomInset)

            let srcX = horizontalInset + sourceColumnWidth / 2
            let dstX = size.width - horizontalInset - destColumnWidth / 2
            let srcAnchorX = horizontalInset + sourceColumnWidth
            let dstAnchorX = size.width - horizontalInset - destColumnWidth

            let srcPositions = Dictionary(
                uniqueKeysWithValues: graph.sourceNodes.map { node in
                    (node.id, CGPoint(x: srcX, y: topInset + CGFloat(node.normalizedY) * usableHeight))
                }
            )
            let dstPositions = Dictionary(
                uniqueKeysWithValues: graph.destinationNodes.map { node in
                    (node.id, CGPoint(x: dstX, y: topInset + CGFloat(node.normalizedY) * usableHeight))
                }
            )

            ZStack {
                FlowLensTheme.canvasBackground
                    .overlay {
                        RadialGradient(
                            colors: [
                                FlowLensTheme.downloadCyan.opacity(0.08),
                                FlowLensTheme.uploadAmber.opacity(0.03),
                                Color.clear
                            ],
                            center: UnitPoint(x: 0.45, y: 0.42),
                            startRadius: 20,
                            endRadius: max(size.width, size.height) * 0.65
                        )
                    }
                    .onTapGesture {
                        onClearFocus()
                    }

                if graph.sourceNodes.isEmpty {
                    FlowCanvasEmptyState(viewMode: viewMode)
                } else {
                    ZStack {
                        // Layer 1: Optical Flow Ribbons (throttled to 30fps and paused when inactive/reduced-motion)
                        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: shouldPauseRibbonAnimation)) { timeline in
                            let elapsed = shouldPauseRibbonAnimation ? 0.0 : timeline.date.timeIntervalSinceReferenceDate
                            Canvas { context, _ in
                                drawRibbons(
                                    context: context,
                                    elapsed: elapsed,
                                    animatePulses: !shouldPauseRibbonAnimation,
                                    srcAnchorX: srcAnchorX,
                                    dstAnchorX: dstAnchorX,
                                    srcPositions: srcPositions,
                                    dstPositions: dstPositions
                                )
                            }
                        }
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)

                        // Layer 2: Column Headers
                        Text(viewMode == .flow ? "YOUR APPS" : "LOCAL SERVICES")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(1.1)
                            .foregroundStyle(FlowLensTheme.secondaryText)
                            .position(x: horizontalInset + 64, y: 24)

                        Text(viewMode == .flow ? "DESTINATIONS" : "LOCAL BINDINGS")
                            .font(.system(size: 10.5, weight: .semibold))
                            .tracking(1.1)
                            .foregroundStyle(FlowLensTheme.secondaryText)
                            .position(x: dstAnchorX + 64, y: 24)

                        // Layer 3: Pre-filtered Mid-Stream Labels
                        ForEach(graph.labeledEdges) { edge in
                            if let sPos = srcPositions[edge.sourceID],
                               let dPos = dstPositions[edge.destinationID],
                               let label = edge.label {
                                let midPoint = bezierMidpoint(
                                    start: CGPoint(x: srcAnchorX, y: sPos.y),
                                    end: CGPoint(x: dstAnchorX, y: dPos.y)
                                )
                                let dimmed = isEdgeDimmed(edge)
                                Text(label)
                                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                                    .foregroundStyle(FlowLensTheme.primaryText.opacity(0.9))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        Capsule()
                                            .fill(FlowLensTheme.panelSurface.opacity(0.88))
                                            .overlay(Capsule().stroke(FlowLensTheme.hairlineBorder, lineWidth: 1))
                                    )
                                    .opacity(dimmed ? 0.15 : 0.95)
                                    .position(x: midPoint.x, y: midPoint.y)
                                    .allowsHitTesting(false)
                                    .accessibilityHidden(true)
                            }
                        }

                        // Layer 4: Source Node Cards
                        ForEach(graph.sourceNodes) { node in
                            if let pos = srcPositions[node.id] {
                                FlowNodeCardView(
                                    title: node.title,
                                    subtitle: node.subtitle,
                                    secondaryBadge: node.secondaryBadge,
                                    side: node.side,
                                    bundleIdentifier: node.bundleIdentifier,
                                    executablePath: node.executablePath,
                                    iconSymbol: node.iconSymbol,
                                    isListening: node.isListening,
                                    dominantDirection: node.dominantDirection,
                                    isSelected: selectedNodeID == node.id,
                                    isHovered: hoveredNodeID == node.id,
                                    isDimmed: isNodeDimmed(node)
                                )
                                .frame(width: sourceColumnWidth, height: nodeHeight)
                                .position(pos)
                                .onHover { inside in
                                    hoveredNodeID = inside ? node.id : (hoveredNodeID == node.id ? nil : hoveredNodeID)
                                }
                                .onTapGesture {
                                    withAnimation(.spring(duration: 0.25, bounce: 0.12)) {
                                        onSelectNode(node.id)
                                    }
                                }
                            }
                        }

                        // Layer 5: Destination Node Cards
                        ForEach(graph.destinationNodes) { node in
                            if let pos = dstPositions[node.id] {
                                FlowNodeCardView(
                                    title: node.title,
                                    subtitle: node.subtitle,
                                    secondaryBadge: node.secondaryBadge,
                                    side: node.side,
                                    bundleIdentifier: node.bundleIdentifier,
                                    executablePath: node.executablePath,
                                    iconSymbol: node.iconSymbol,
                                    isListening: node.isListening,
                                    dominantDirection: node.dominantDirection,
                                    isSelected: selectedNodeID == node.id,
                                    isHovered: hoveredNodeID == node.id,
                                    isDimmed: isNodeDimmed(node)
                                )
                                .frame(width: destColumnWidth, height: nodeHeight)
                                .position(pos)
                                .onHover { inside in
                                    hoveredNodeID = inside ? node.id : (hoveredNodeID == node.id ? nil : hoveredNodeID)
                                }
                                .onTapGesture {
                                    withAnimation(.spring(duration: 0.25, bounce: 0.12)) {
                                        onSelectNode(node.id)
                                    }
                                }
                            }
                        }
                    }
                    .scaleEffect(zoomScale)
                    .offset(panOffset)
                    .animation(.spring(duration: 0.35, bounce: 0.1), value: graph.sourceNodes.map(\.id))
                }

                FlowCanvasHUD(
                    hiddenIdleCount: graph.hiddenIdleCount,
                    hasFocus: focusedNodeID != nil,
                    isTransformed: abs(zoomScale - 1.0) > 0.02 || panOffset != .zero,
                    onClearFocus: {
                        withAnimation(.easeOut(duration: 0.2)) {
                            onClearFocus()
                        }
                    },
                    onResetView: {
                        withAnimation(.spring(duration: 0.3)) {
                            baseZoomScale = 1.0
                            zoomScale = 1.0
                            panOffset = .zero
                            dragStartOffset = .zero
                        }
                    }
                )
            }
            .contentShape(Rectangle())
            .gesture(
                MagnifyGesture()
                    .onChanged { value in
                        zoomScale = min(2.0, max(0.65, baseZoomScale * value.magnification))
                    }
                    .onEnded { _ in
                        baseZoomScale = zoomScale
                    }
            )
            .simultaneousGesture(
                DragGesture(minimumDistance: 12)
                    .onChanged { value in
                        panOffset = CGSize(
                            width: dragStartOffset.width + value.translation.width,
                            height: dragStartOffset.height + value.translation.height
                        )
                    }
                    .onEnded { _ in
                        dragStartOffset = panOffset
                    }
            )
        }
    }

    private func isNodeDimmed(_ node: FlowNode) -> Bool {
        let activeAnchor = hoveredNodeID ?? focusedNodeID
        guard let activeAnchor else { return false }
        if node.id == activeAnchor { return false }
        return !graph.edges.contains {
            ($0.sourceID == activeAnchor && $0.destinationID == node.id)
                || ($0.destinationID == activeAnchor && $0.sourceID == node.id)
        }
    }

    private func isEdgeDimmed(_ edge: FlowEdge) -> Bool {
        let activeAnchor = hoveredNodeID ?? focusedNodeID
        guard let activeAnchor else { return false }
        return edge.sourceID != activeAnchor && edge.destinationID != activeAnchor
    }

    private func drawRibbons(
        context: GraphicsContext,
        elapsed: TimeInterval,
        animatePulses: Bool,
        srcAnchorX: CGFloat,
        dstAnchorX: CGFloat,
        srcPositions: [String: CGPoint],
        dstPositions: [String: CGPoint]
    ) {
        var additiveContext = context
        additiveContext.blendMode = .plusLighter

        for edge in graph.edges {
            guard let srcPos = srcPositions[edge.sourceID],
                  let dstPos = dstPositions[edge.destinationID] else { continue }

            let start = CGPoint(x: srcAnchorX, y: srcPos.y)
            let end = CGPoint(x: dstAnchorX, y: dstPos.y)
            let spanX = max(40, end.x - start.x)
            let c1 = CGPoint(x: start.x + spanX * 0.44, y: start.y)
            let c2 = CGPoint(x: end.x - spanX * 0.44, y: end.y)

            var path = Path()
            path.move(to: start)
            path.addCurve(to: end, control1: c1, control2: c2)

            let dimmed = isEdgeDimmed(edge)
            let baseOpacity: Double = dimmed ? 0.08 : 0.85
            let coreWidth = CGFloat(1.8 + edge.normalizedWeight * 9.5)

            let startColor: Color
            let endColor: Color
            switch edge.direction {
            case .upload:
                startColor = FlowLensTheme.uploadAmber
                endColor = FlowLensTheme.uploadCoral
            case .download, .balanced:
                startColor = FlowLensTheme.downloadCyan
                endColor = FlowLensTheme.downloadElectric
            }

            let gradient = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [startColor.opacity(baseOpacity), endColor.opacity(baseOpacity * 0.92)]),
                startPoint: start,
                endPoint: end
            )

            additiveContext.stroke(
                path,
                with: .linearGradient(
                    Gradient(colors: [
                        startColor.opacity(baseOpacity * 0.22),
                        endColor.opacity(baseOpacity * 0.18)
                    ]),
                    startPoint: start,
                    endPoint: end
                ),
                style: StrokeStyle(lineWidth: coreWidth * 2.5, lineCap: .round)
            )

            additiveContext.stroke(
                path,
                with: gradient,
                style: StrokeStyle(lineWidth: coreWidth, lineCap: .round)
            )

            if !dimmed {
                additiveContext.stroke(
                    path,
                    with: .color(Color.white.opacity(0.35 * edge.normalizedWeight)),
                    style: StrokeStyle(lineWidth: max(1.0, coreWidth * 0.24), lineCap: .round)
                )

                if animatePulses {
                    let speed = 0.22 + edge.normalizedWeight * 0.48
                    let pulseCount = edge.normalizedWeight > 0.6 ? 2 : 1
                    let seed = Double(abs(edge.id.hashValue % 100)) / 100.0

                    for i in 0..<pulseCount {
                        var t = (elapsed * speed + seed + Double(i) * 0.5).truncatingRemainder(dividingBy: 1.0)
                        if edge.direction == .download {
                            t = 1.0 - t
                        }
                        let pt = cubicBezierPoint(t: CGFloat(t), p0: start, p1: c1, p2: c2, p3: end)
                        let radius = CGFloat(2.2 + edge.normalizedWeight * 3.0)
                        let halo = CGRect(x: pt.x - radius * 2.2, y: pt.y - radius * 2.2, width: radius * 4.4, height: radius * 4.4)
                        let core = CGRect(x: pt.x - radius, y: pt.y - radius, width: radius * 2, height: radius * 2)

                        additiveContext.fill(
                            Path(ellipseIn: halo),
                            with: .color(startColor.opacity(0.32))
                        )
                        additiveContext.fill(
                            Path(ellipseIn: core),
                            with: .color(Color.white.opacity(0.85))
                        )
                    }
                }
            }
        }
    }

    private func bezierMidpoint(start: CGPoint, end: CGPoint) -> CGPoint {
        let spanX = max(40, end.x - start.x)
        let c1 = CGPoint(x: start.x + spanX * 0.44, y: start.y)
        let c2 = CGPoint(x: end.x - spanX * 0.44, y: end.y)
        return cubicBezierPoint(t: 0.42, p0: start, p1: c1, p2: c2, p3: end)
    }

    private func cubicBezierPoint(t: CGFloat, p0: CGPoint, p1: CGPoint, p2: CGPoint, p3: CGPoint) -> CGPoint {
        let u = 1.0 - t
        let tt = t * t
        let uu = u * u
        let uuu = uu * u
        let ttt = tt * t

        let x = uuu * p0.x + 3 * uu * t * p1.x + 3 * u * tt * p2.x + ttt * p3.x
        let y = uuu * p0.y + 3 * uu * t * p1.y + 3 * u * tt * p2.y + ttt * p3.y
        return CGPoint(x: x, y: y)
    }
}

private struct FlowCanvasEmptyState: View {
    let viewMode: ViewMode

    var body: some View {
        VStack(spacing: 12) {
            FlowLensPrismMark(size: 40)
            Text(viewMode == .flow ? "No Active Traffic" : "No Matching Local Ports")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(FlowLensTheme.primaryText)
            Text(
                viewMode == .flow
                    ? "Switch the filter to All Traffic or turn on Mock mode to preview sample flows."
                    : "Start a local server (like node, vite, or postgres) or turn on Mock mode to view local ports."
            )
            .font(.system(size: 12.5))
            .foregroundStyle(FlowLensTheme.secondaryText)
            .multilineTextAlignment(.center)
            .frame(maxWidth: 340)
        }
    }
}

private struct FlowCanvasHUD: View {
    let hiddenIdleCount: Int
    let hasFocus: Bool
    let isTransformed: Bool
    let onClearFocus: () -> Void
    let onResetView: () -> Void

    var body: some View {
        VStack {
            Spacer()
            HStack(spacing: 8) {
                if hiddenIdleCount > 0 {
                    Text("+\(hiddenIdleCount) quiet apps hidden")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(FlowLensTheme.secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule()
                                .fill(FlowLensTheme.panelSurface.opacity(0.82))
                                .overlay(Capsule().stroke(FlowLensTheme.hairlineBorder, lineWidth: 1))
                        )
                }

                if hasFocus {
                    Button(action: onClearFocus) {
                        Label("Clear Focus", systemImage: "eye")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(FlowLensTheme.downloadCyan)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule()
                                    .fill(FlowLensTheme.downloadCyan.opacity(0.14))
                                    .overlay(Capsule().stroke(FlowLensTheme.downloadCyan.opacity(0.35), lineWidth: 1))
                            )
                    }
                    .buttonStyle(.plain)
                }

                if isTransformed {
                    Button(action: onResetView) {
                        Label("Reset View", systemImage: "arrow.counterclockwise")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(FlowLensTheme.secondaryText)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule()
                                    .fill(FlowLensTheme.panelSurface.opacity(0.85))
                                    .overlay(Capsule().stroke(FlowLensTheme.hairlineBorder, lineWidth: 1))
                            )
                    }
                    .buttonStyle(.plain)
                }

                Spacer()
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 14)
        }
    }
}

/// Narrow-input node card view so SwiftUI skips re-evaluating unchanged cards.
private struct FlowNodeCardView: View {
    let title: String
    let subtitle: String
    let secondaryBadge: String?
    let side: GraphNodeSide
    let bundleIdentifier: String?
    let executablePath: String?
    let iconSymbol: String
    let isListening: Bool
    let dominantDirection: FlowDirection
    let isSelected: Bool
    let isHovered: Bool
    let isDimmed: Bool

    var body: some View {
        HStack(spacing: 11) {
            nodeIcon

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(FlowLensTheme.primaryText)
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    if let badge = secondaryBadge {
                        HStack(spacing: 4) {
                            if badge == "LISTEN" {
                                Circle()
                                    .fill(FlowLensTheme.listenGreen)
                                    .frame(width: 5, height: 5)
                            }
                            Text(badge)
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(badge == "LISTEN" ? FlowLensTheme.listenGreen : FlowLensTheme.secondaryText)
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(badge == "LISTEN" ? FlowLensTheme.listenGreen.opacity(0.14) : Color.white.opacity(0.06))
                        )
                    }
                }

                Text(subtitle)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(subtitleColor)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isHovered || isSelected ? FlowLensTheme.cardHover.opacity(0.96) : FlowLensTheme.cardSurface.opacity(0.92))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(borderStyle, lineWidth: isSelected ? 1.5 : 1)
                )
                .shadow(
                    color: isSelected ? FlowLensTheme.downloadCyan.opacity(0.32) : Color.black.opacity(0.35),
                    radius: isSelected ? 14 : 6,
                    y: 3
                )
        )
        .opacity(isDimmed ? 0.22 : 1.0)
        .animation(.easeOut(duration: 0.18), value: isDimmed)
        .animation(.easeOut(duration: 0.15), value: isHovered)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(subtitle)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var subtitleColor: Color {
        if isListening {
            return FlowLensTheme.secondaryText
        }
        switch dominantDirection {
        case .upload: return FlowLensTheme.uploadAmber
        case .download: return FlowLensTheme.downloadCyan
        case .balanced: return FlowLensTheme.secondaryText
        }
    }

    private var borderStyle: AnyShapeStyle {
        if isSelected {
            return AnyShapeStyle(FlowLensTheme.downloadCyan.opacity(0.88))
        }
        if isHovered {
            return AnyShapeStyle(FlowLensTheme.specularHighlight)
        }
        return AnyShapeStyle(FlowLensTheme.hairlineBorder)
    }

    @ViewBuilder
    private var nodeIcon: some View {
        if side == .source,
           let nsImage = AppIconCache.shared.icon(bundleIdentifier: bundleIdentifier, executablePath: executablePath) {
            Image(nsImage: nsImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 30, height: 30)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        } else {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(iconTint.opacity(0.16))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(iconTint.opacity(0.35), lineWidth: 0.8)
                    )
                Image(systemName: iconSymbol)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(iconTint)
            }
            .frame(width: 30, height: 30)
        }
    }

    private var iconTint: Color {
        if isListening { return FlowLensTheme.listenGreen }
        switch dominantDirection {
        case .upload: return FlowLensTheme.uploadAmber
        case .download: return FlowLensTheme.downloadCyan
        case .balanced: return FlowLensTheme.secondaryText
        }
    }
}
