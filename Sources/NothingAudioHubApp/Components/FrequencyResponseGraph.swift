import NothingAudioHubCore
import SwiftUI

/// Interactive 20 Hz – 20 kHz logarithmic Frequency Response visualizer.
/// Plots the dashed SoundGuys B&K 5128 stock curve vs. solid red EQ-corrected curve
/// with unclipped axis labels, band markers, and hover crosshair inspection.
struct FrequencyResponseGraph: View {
    let samples: [FrequencyCurveSample]
    let bands: [PeqBand]
    let palette: HubThemePalette
    var showBandNodes: Bool = true
    var accessibilitySummary: String = "Frequency response graph"
    @Binding var hoverLocation: CGPoint?

    private static let minHz = 20.0
    private static let maxHz = 20000.0
    private static let minDb = -14.0
    private static let maxDb = 16.0
    private static let logMin = log10(minHz)
    private static let logMax = log10(maxHz)

    private static let freqTicks: [(Double, String)] = [
        (20, "20"),
        (50, "50"),
        (100, "100"),
        (200, "200"),
        (500, "500"),
        (1000, "1k"),
        (2000, "2k"),
        (5000, "5k"),
        (10000, "10k"),
        (20000, "20k"),
    ]
    private static let dbTicks: [Double] = [-12, -6, 0, 6, 12]

    var body: some View {
        Canvas { context, size in
            guard size.width >= 80, size.height >= 80 else { return }

            // Generous fixed axis gutters guarantee axis labels are NEVER clipped
            let padLeft: CGFloat = 34
            let padRight: CGFloat = 14
            let padTop: CGFloat = 12
            let padBottom: CGFloat = 24
            let plot = CGRect(
                x: padLeft,
                y: padTop,
                width: max(20, size.width - padLeft - padRight),
                height: max(20, size.height - padTop - padBottom)
            )

            let gridColor = palette.border.color
            let axisColor = palette.secondaryText.color
            let stockColor = palette.stockCurve.color
            let accentColor = palette.accentRed.color

            // Horizontal dB lines & Y-axis labels
            for db in Self.dbTicks {
                let y = dbToY(db, in: plot)
                var line = Path()
                line.move(to: CGPoint(x: plot.minX, y: y))
                line.addLine(to: CGPoint(x: plot.maxX, y: y))
                if abs(db) < 0.01 {
                    context.stroke(line, with: .color(axisColor.opacity(0.6)), style: StrokeStyle(lineWidth: 1, dash: [2, 4]))
                } else {
                    context.stroke(line, with: .color(gridColor), lineWidth: 1)
                }

                let label = db > 0 ? "+\(Int(db))" : "\(Int(db))"
                let text = Text(label)
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(axisColor)
                let resolved = context.resolve(text)
                let textSize = resolved.measure(in: CGSize(width: padLeft - 4, height: 14))
                let clampedY = min(max(y, textSize.height / 2), plot.maxY - textSize.height / 2)
                context.draw(resolved, at: CGPoint(x: plot.minX - 6, y: clampedY), anchor: .trailing)
            }

            // Vertical log-frequency lines & X-axis labels
            for (hz, label) in Self.freqTicks {
                let x = hzToX(hz, in: plot)
                var line = Path()
                line.move(to: CGPoint(x: x, y: plot.minY))
                line.addLine(to: CGPoint(x: x, y: plot.maxY))
                context.stroke(line, with: .color(gridColor), lineWidth: 1)

                let text = Text(label)
                    .font(.system(size: 8.5, weight: .medium, design: .monospaced))
                    .foregroundColor(axisColor)
                let resolved = context.resolve(text)
                let textSize = resolved.measure(in: CGSize(width: 30, height: 14))
                let clampedX = min(max(x, padLeft + textSize.width / 2 - 4), size.width - textSize.width / 2 - 2)
                let labelY = min(plot.maxY + 11, size.height - textSize.height / 2 - 1)
                context.draw(resolved, at: CGPoint(x: clampedX, y: labelY), anchor: .center)
            }

            guard samples.count >= 2 else { return }

            // Translucent correction delta fill between stock and corrected curves
            var deltaPath = Path()
            deltaPath.move(to: CGPoint(x: hzToX(samples[0].frequencyHz, in: plot), y: dbToY(samples[0].stockDb, in: plot)))
            for s in samples.dropFirst() {
                deltaPath.addLine(to: CGPoint(x: hzToX(s.frequencyHz, in: plot), y: dbToY(s.stockDb, in: plot)))
            }
            for s in samples.reversed() {
                deltaPath.addLine(to: CGPoint(x: hzToX(s.frequencyHz, in: plot), y: dbToY(s.correctedDb, in: plot)))
            }
            deltaPath.closeSubpath()
            context.fill(deltaPath, with: .color(palette.accentRedSoft.color))

            // Dashed SoundGuys B&K 5128 stock curve
            let stockPath = buildCurvePath(samples: samples, in: plot) { $0.stockDb }
            context.stroke(
                stockPath,
                with: .color(stockColor),
                style: StrokeStyle(lineWidth: 1.4, lineJoin: .round, dash: [4, 3])
            )

            // Solid Nothing Red corrected curve
            let correctedPath = buildCurvePath(samples: samples, in: plot) { $0.correctedDb }
            context.stroke(
                correctedPath,
                with: .color(accentColor),
                style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round)
            )

            // Band center markers
            if showBandNodes {
                for band in bands {
                    let bx = hzToX(band.frequencyHz, in: plot)
                    let nearest = findNearestSample(samples, targetHz: band.frequencyHz)
                    let by = dbToY(nearest.correctedDb, in: plot)
                    let dotRect = CGRect(x: bx - 3.2, y: by - 3.2, width: 6.4, height: 6.4)
                    context.fill(Path(ellipseIn: dotRect), with: .color(accentColor))
                    context.stroke(Path(ellipseIn: dotRect), with: .color(palette.primaryText.color), lineWidth: 1.0)
                }
            }

            // Hover crosshair & compact readout HUD
            if let hover = hoverLocation, plot.contains(hover) {
                let hoverHz = xToHz(hover.x, in: plot)
                let sample = findNearestSample(samples, targetHz: hoverHz)
                let sx = hzToX(sample.frequencyHz, in: plot)
                let syStock = dbToY(sample.stockDb, in: plot)
                let syCorr = dbToY(sample.correctedDb, in: plot)

                var cross = Path()
                cross.move(to: CGPoint(x: sx, y: plot.minY))
                cross.addLine(to: CGPoint(x: sx, y: plot.maxY))
                context.stroke(cross, with: .color(axisColor.opacity(0.8)), style: StrokeStyle(lineWidth: 0.9, dash: [2, 2]))

                context.fill(Path(ellipseIn: CGRect(x: sx - 2.8, y: syStock - 2.8, width: 5.6, height: 5.6)), with: .color(stockColor))
                let corrDot = CGRect(x: sx - 3.6, y: syCorr - 3.6, width: 7.2, height: 7.2)
                context.fill(Path(ellipseIn: corrDot), with: .color(accentColor))
                context.stroke(Path(ellipseIn: corrDot), with: .color(palette.primaryText.color), lineWidth: 1.0)

                let hzStr = sample.frequencyHz >= 1000.0
                    ? String(format: "%.2fkHz", sample.frequencyHz / 1000.0)
                    : String(format: "%.0fHz", sample.frequencyHz)
                let hudStr = String(
                    format: "%@  STK %+.1f  EQ %+.1f  OUT %+.1f dB",
                    hzStr, sample.stockDb, sample.eqDeltaDb, sample.correctedDb
                )
                let hudText = Text(hudStr)
                    .font(.system(size: 9.0, weight: .medium, design: .monospaced))
                    .foregroundColor(palette.primaryText.color)
                let resolvedHud = context.resolve(hudText)
                let hudSize = resolvedHud.measure(in: CGSize(width: plot.width, height: 18))
                let boxW = hudSize.width + 12
                let boxH = hudSize.height + 6
                let boxX = (sx + 8 + boxW <= plot.maxX) ? (sx + 8) : max(plot.minX + 2, sx - boxW - 8)
                let boxRect = CGRect(x: boxX, y: plot.minY + 3, width: boxW, height: boxH)
                let rounded = Path(roundedRect: boxRect, cornerRadius: 4)
                context.fill(rounded, with: .color(palette.tooltipBg.color))
                context.stroke(rounded, with: .color(gridColor), lineWidth: 1.0)
                context.draw(resolvedHud, at: CGPoint(x: boxRect.midX, y: boxRect.midY), anchor: .center)
            }
        }
        .frame(minHeight: 176)
        .onContinuousHover { phase in
            switch phase {
            case .active(let pt):
                hoverLocation = pt
            case .ended:
                hoverLocation = nil
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilitySummary)
    }

    private func buildCurvePath(
        samples: [FrequencyCurveSample],
        in plot: CGRect,
        selector: (FrequencyCurveSample) -> Double
    ) -> Path {
        var path = Path()
        guard let first = samples.first else { return path }
        path.move(to: CGPoint(x: hzToX(first.frequencyHz, in: plot), y: dbToY(selector(first), in: plot)))
        for s in samples.dropFirst() {
            path.addLine(to: CGPoint(x: hzToX(s.frequencyHz, in: plot), y: dbToY(selector(s), in: plot)))
        }
        return path
    }

    private func findNearestSample(_ samples: [FrequencyCurveSample], targetHz: Double) -> FrequencyCurveSample {
        let logTarget = log10(min(max(targetHz, Self.minHz), Self.maxHz))
        var best = samples[0]
        var bestDist = Double.greatestFiniteMagnitude
        for s in samples {
            let d = abs(log10(s.frequencyHz) - logTarget)
            if d < bestDist {
                bestDist = d
                best = s
            }
        }
        return best
    }

    private func hzToX(_ hz: Double, in plot: CGRect) -> CGFloat {
        let clamped = min(max(hz, Self.minHz), Self.maxHz)
        let t = (log10(clamped) - Self.logMin) / (Self.logMax - Self.logMin)
        return plot.minX + CGFloat(t) * plot.width
    }

    private func xToHz(_ x: CGFloat, in plot: CGRect) -> Double {
        let t = min(max(Double((x - plot.minX) / max(plot.width, 1)), 0.0), 1.0)
        return pow(10.0, Self.logMin + t * (Self.logMax - Self.logMin))
    }

    private func dbToY(_ db: Double, in plot: CGRect) -> CGFloat {
        let clamped = min(max(db, Self.minDb), Self.maxDb)
        let t = (clamped - Self.minDb) / (Self.maxDb - Self.minDb)
        return plot.maxY - CGFloat(t) * plot.height
    }
}
