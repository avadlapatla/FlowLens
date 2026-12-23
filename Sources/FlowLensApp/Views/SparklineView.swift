import FlowLensCore
import SwiftUI

struct SparklineView: View {
    let points: [ThroughputPoint]
    var height: CGFloat = 78

    private static let emptyFallbackPoints: [ThroughputPoint] = [
        ThroughputPoint(bytesInPerSec: 0, bytesOutPerSec: 0),
        ThroughputPoint(bytesInPerSec: 0, bytesOutPerSec: 0)
    ]

    var body: some View {
        Canvas { context, size in
            let rect = CGRect(origin: .zero, size: size)

            let gridColor = Color.white.opacity(0.06)
            for step in 1...3 {
                let y = rect.height * CGFloat(step) / 4.0
                var gridPath = Path()
                gridPath.move(to: CGPoint(x: 0, y: y))
                gridPath.addLine(to: CGPoint(x: rect.width, y: y))
                context.stroke(gridPath, with: .color(gridColor), lineWidth: 0.75)
            }

            let samples = points.count >= 2 ? points : Self.emptyFallbackPoints
            let maxVal = max(
                1024.0,
                samples.map { max($0.bytesInPerSec, $0.bytesOutPerSec) }.max() ?? 1024.0
            ) * 1.15

            drawSeries(
                context: context,
                size: size,
                values: samples.map(\.bytesInPerSec),
                maxVal: maxVal,
                strokeColor: FlowLensTheme.downloadCyan,
                fillTop: FlowLensTheme.downloadCyan.opacity(0.26)
            )

            drawSeries(
                context: context,
                size: size,
                values: samples.map(\.bytesOutPerSec),
                maxVal: maxVal,
                strokeColor: FlowLensTheme.uploadAmber,
                fillTop: FlowLensTheme.uploadAmber.opacity(0.18)
            )
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Throughput history chart")
        .accessibilityValue(accessibilitySummary)
    }

    private var accessibilitySummary: String {
        guard let latest = points.last else { return "No traffic recorded" }
        return "Download \(ByteRateFormatter.formatRate(latest.bytesInPerSec)), upload \(ByteRateFormatter.formatRate(latest.bytesOutPerSec))"
    }

    private func drawSeries(
        context: GraphicsContext,
        size: CGSize,
        values: [Double],
        maxVal: Double,
        strokeColor: Color,
        fillTop: Color
    ) {
        guard values.count >= 2 else { return }
        let stepX = size.width / CGFloat(values.count - 1)
        let pts: [CGPoint] = values.enumerated().map { index, val in
            let x = CGFloat(index) * stepX
            let normalized = min(1.0, max(0.0, val / maxVal))
            let y = size.height - CGFloat(normalized) * (size.height - 10) - 5
            return CGPoint(x: x, y: y)
        }

        var linePath = Path()
        linePath.move(to: pts[0])
        for i in 1..<pts.count {
            let prev = pts[i - 1]
            let cur = pts[i]
            let midX = (prev.x + cur.x) / 2
            linePath.addCurve(
                to: cur,
                control1: CGPoint(x: midX, y: prev.y),
                control2: CGPoint(x: midX, y: cur.y)
            )
        }

        var areaPath = linePath
        areaPath.addLine(to: CGPoint(x: pts.last!.x, y: size.height))
        areaPath.addLine(to: CGPoint(x: pts.first!.x, y: size.height))
        areaPath.closeSubpath()

        context.fill(
            areaPath,
            with: .linearGradient(
                Gradient(colors: [fillTop, Color.clear]),
                startPoint: CGPoint(x: 0, y: 0),
                endPoint: CGPoint(x: 0, y: size.height)
            )
        )

        context.stroke(
            linePath,
            with: .color(strokeColor.opacity(0.35)),
            style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round)
        )
        context.stroke(
            linePath,
            with: .color(strokeColor),
            style: StrokeStyle(lineWidth: 1.8, lineCap: .round, lineJoin: .round)
        )

        if let last = pts.last {
            let dotRect = CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)
            context.fill(Path(ellipseIn: dotRect), with: .color(strokeColor))
        }
    }
}
