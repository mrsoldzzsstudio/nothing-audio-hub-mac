import NothingAudioHubCore
import SwiftUI

/// Bipolar parametric EQ gain slider that fills outward from the center 0 dB point
/// toward the thumb (rightward for boost, leftward for cut), rather than from the left edge.
/// Stateless view driven strictly by `@Binding` (no `@State` macros).
struct CenterZeroGainSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    let step: Double
    let palette: HubThemePalette
    let accessibilityLabel: String
    let accessibilityValueText: String

    private let thumbSize: CGFloat = 12.0
    private let trackHeight: CGFloat = 4.0

    init(
        value: Binding<Double>,
        in range: ClosedRange<Double> = -12.0...12.0,
        step: Double = 0.1,
        palette: HubThemePalette,
        accessibilityLabel: String,
        accessibilityValueText: String
    ) {
        self._value = value
        self.range = range
        self.step = step
        self.palette = palette
        self.accessibilityLabel = accessibilityLabel
        self.accessibilityValueText = accessibilityValueText
    }

    var body: some View {
        GeometryReader { geo in
            let width = max(geo.size.width, thumbSize)
            let radius = thumbSize * 0.5
            let usableWidth = max(1.0, width - thumbSize)
            let span = max(1e-6, range.upperBound - range.lowerBound)

            let zeroFraction = CGFloat(min(max((0.0 - range.lowerBound) / span, 0.0), 1.0))
            let valFraction = CGFloat(min(max((value - range.lowerBound) / span, 0.0), 1.0))

            let centerX = radius + zeroFraction * usableWidth
            let thumbX = radius + valFraction * usableWidth
            let fillMinX = min(centerX, thumbX)
            let fillWidth = abs(thumbX - centerX)
            let midY = geo.size.height * 0.5

            ZStack(alignment: .leading) {
                // Full neutral track
                Capsule()
                    .fill(palette.pillBorder.color.opacity(palette.isDark ? 0.55 : 0.45))
                    .frame(width: usableWidth, height: trackHeight)
                    .position(x: width * 0.5, y: midY)

                // Center 0 dB reference tick
                RoundedRectangle(cornerRadius: 0.75)
                    .fill(palette.secondaryText.color.opacity(0.65))
                    .frame(width: 1.5, height: 10)
                    .position(x: centerX, y: midY)

                // Active bipolar fill drawn strictly from 0 dB toward thumb
                if fillWidth > 0.5 {
                    Capsule()
                        .fill(palette.accentRed.color)
                        .frame(width: fillWidth, height: trackHeight)
                        .position(x: fillMinX + fillWidth * 0.5, y: midY)
                }

                // Thumb knob
                Circle()
                    .fill(palette.isDark ? Color.white : Color.white)
                    .overlay(
                        Circle()
                            .strokeBorder(
                                palette.isDark ? Color.black.opacity(0.25) : palette.primaryText.color.opacity(0.32),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: Color.black.opacity(palette.isDark ? 0.35 : 0.16), radius: 1.5, x: 0, y: 0.5)
                    .frame(width: thumbSize, height: thumbSize)
                    .position(x: thumbX, y: midY)
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let clampedX = min(max(gesture.location.x - radius, 0.0), usableWidth)
                        let fraction = Double(clampedX / usableWidth)
                        let raw = range.lowerBound + fraction * span
                        let snapped = (raw / step).rounded() * step
                        let finalVal = min(max(snapped, range.lowerBound), range.upperBound)
                        value = abs(finalVal) < (step * 0.5) ? 0.0 : finalVal
                    }
            )
            .onTapGesture(count: 2) {
                value = 0.0
            }
        }
        .frame(height: 20)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValueText)
        .accessibilityAdjustableAction { direction in
            let delta = 0.5
            switch direction {
            case .increment:
                value = min(range.upperBound, ((value + delta) * 10.0).rounded() / 10.0)
            case .decrement:
                value = max(range.lowerBound, ((value - delta) * 10.0).rounded() / 10.0)
            @unknown default:
                break
            }
        }
    }
}
