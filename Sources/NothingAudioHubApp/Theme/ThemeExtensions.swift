import NothingAudioHubCore
import SwiftUI

extension RGBHex {
    var color: Color {
        Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

extension HubThemePalette {
    static func resolve(preference: AppThemePreference, systemColorScheme: ColorScheme) -> HubThemePalette {
        switch preference {
        case .carbon: return .carbon
        case .paper: return .paper
        case .system: return systemColorScheme == .dark ? .carbon : .paper
        }
    }

    var preferredColorScheme: ColorScheme {
        isDark ? .dark : .light
    }
}

/// Consistent pill button style with padding and >= 24 pt hit target INSIDE the pill surface
/// so backgrounds always properly enclose labels.
struct PillButtonStyle: ButtonStyle {
    let palette: HubThemePalette
    let isActive: Bool
    let isAccent: Bool
    let isMutedHighlight: Bool
    let isDisabled: Bool
    let horizontalPadding: CGFloat
    let verticalPadding: CGFloat
    let minHeight: CGFloat
    let minWidth: CGFloat?
    let expandWidth: Bool

    init(
        palette: HubThemePalette,
        isActive: Bool,
        isAccent: Bool = false,
        isMutedHighlight: Bool = false,
        isDisabled: Bool = false,
        horizontalPadding: CGFloat = 10,
        verticalPadding: CGFloat = 4,
        minHeight: CGFloat = 26,
        minWidth: CGFloat? = nil,
        expandWidth: Bool = false
    ) {
        self.palette = palette
        self.isActive = isActive
        self.isAccent = isAccent
        self.isMutedHighlight = isMutedHighlight
        self.isDisabled = isDisabled
        self.horizontalPadding = horizontalPadding
        self.verticalPadding = verticalPadding
        self.minHeight = max(24, minHeight)
        self.minWidth = minWidth
        self.expandWidth = expandWidth
    }

    func makeBody(configuration: Configuration) -> some View {
        let bg: Color = {
            if isActive {
                return isAccent ? palette.accentRed.color : palette.pillActiveBg.color
            }
            if isMutedHighlight {
                return palette.pillActiveBg.color.opacity(palette.isDark ? 0.22 : 0.14)
            }
            return configuration.isPressed ? palette.cardHover.color : palette.pillIdle.color
        }()

        let fg: Color = {
            if isActive {
                return isAccent ? Color.white : palette.pillActiveFg.color
            }
            if isMutedHighlight {
                return palette.primaryText.color.opacity(0.9)
            }
            return palette.pillIdleFg.color
        }()

        let border: Color = {
            if isActive {
                return isAccent ? palette.accentRed.color : palette.pillActiveBg.color
            }
            if isMutedHighlight {
                return palette.pillActiveBg.color.opacity(palette.isDark ? 0.48 : 0.38)
            }
            return palette.pillBorder.color
        }()

        return configuration.label
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(minWidth: minWidth, maxWidth: expandWidth ? .infinity : nil, minHeight: minHeight)
            .foregroundStyle(fg)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(bg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(border, lineWidth: isMutedHighlight ? 1.2 : 1)
            )
            .opacity(isDisabled ? 0.38 : (configuration.isPressed ? 0.86 : 1.0))
            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct CardContainerModifier: ViewModifier {
    let palette: HubThemePalette
    var padding: CGFloat = 12

    func body(content: Content) -> some View {
        content
            .padding(padding)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(palette.card.color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.border.color, lineWidth: 1)
            )
    }
}

extension View {
    func hubCard(_ palette: HubThemePalette, padding: CGFloat = 12) -> some View {
        modifier(CardContainerModifier(palette: palette, padding: padding))
    }
}
