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

struct PillButtonStyle: ButtonStyle {
    let palette: HubThemePalette
    let isActive: Bool
    let isAccent: Bool
    let isDisabled: Bool

    init(
        palette: HubThemePalette,
        isActive: Bool,
        isAccent: Bool = false,
        isDisabled: Bool = false
    ) {
        self.palette = palette
        self.isActive = isActive
        self.isAccent = isAccent
        self.isDisabled = isDisabled
    }

    func makeBody(configuration: Configuration) -> some View {
        let bg: Color = {
            if isActive {
                return isAccent ? palette.accentRed.color : palette.pillActiveBg.color
            }
            return configuration.isPressed ? palette.cardHover.color : palette.pillIdle.color
        }()

        let fg: Color = {
            if isActive {
                return isAccent ? Color.white : palette.pillActiveFg.color
            }
            return palette.pillIdleFg.color
        }()

        let border: Color = isActive
            ? (isAccent ? palette.accentRed.color : palette.pillActiveBg.color)
            : palette.pillBorder.color

        return configuration.label
            .foregroundStyle(fg)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(bg)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(border, lineWidth: 1)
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
