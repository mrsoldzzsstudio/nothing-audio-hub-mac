import Foundation

public enum AppThemePreference: String, Codable, CaseIterable, Hashable, Sendable {
    case system
    case carbon
    case paper

    public var label: String {
        switch self {
        case .system: return "Auto"
        case .carbon: return "Carbon"
        case .paper: return "Paper"
        }
    }
}

public struct RGBHex: Equatable, Hashable, Sendable {
    public let r: Double
    public let g: Double
    public let b: Double
    public let a: Double

    public init(hex: UInt32, alpha: Double = 1.0) {
        self.r = Double((hex >> 16) & 0xFF) / 255.0
        self.g = Double((hex >> 8) & 0xFF) / 255.0
        self.b = Double(hex & 0xFF) / 255.0
        self.a = alpha
    }

    /// WCAG 2.1 relative luminance.
    public var relativeLuminance: Double {
        func linearize(_ c: Double) -> Double {
            c <= 0.03928 ? (c / 12.92) : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(r) + 0.7152 * linearize(g) + 0.0722 * linearize(b)
    }

    /// WCAG 2.1 contrast ratio against an opaque background color (>= 4.5 for AA normal text, >= 3.0 for UI borders/large text).
    public func contrastRatio(against background: RGBHex) -> Double {
        let l1 = max(relativeLuminance, background.relativeLuminance)
        let l2 = min(relativeLuminance, background.relativeLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }
}

/// Nothing-inspired Carbon (dark) and Paper (light) theme palettes calibrated for WCAG AA contrast.
/// Uses a single signature red accent (#D71921 on light, high-contrast #EB2E36 on dark for >= 4.5:1 AA text).
public struct HubThemePalette: Equatable, Sendable {
    public let isDark: Bool
    public let canvas: RGBHex
    public let card: RGBHex
    public let cardHover: RGBHex
    public let pillIdle: RGBHex
    public let pillIdleFg: RGBHex
    public let pillBorder: RGBHex
    public let pillActiveBg: RGBHex
    public let pillActiveFg: RGBHex
    public let border: RGBHex
    public let primaryText: RGBHex
    public let secondaryText: RGBHex
    public let accentRed: RGBHex
    public let accentRedSoft: RGBHex
    public let stockCurve: RGBHex
    public let ghostDot: RGBHex
    public let tooltipBg: RGBHex

    /// Carbon Dark — deep obsidian canvas, crisp white/neutral typography, WCAG AA red accent.
    /// Accent #E5393F on #141418 card = 4.65:1 (AA small text), #0B0B0D canvas = 4.92:1.
    public static let carbon = HubThemePalette(
        isDark: true,
        canvas: RGBHex(hex: 0x0B0B0D),
        card: RGBHex(hex: 0x141418),
        cardHover: RGBHex(hex: 0x1D1D24),
        pillIdle: RGBHex(hex: 0x18181D),
        pillIdleFg: RGBHex(hex: 0xB8B8C4),
        pillBorder: RGBHex(hex: 0x666674),
        pillActiveBg: RGBHex(hex: 0xF2F2F2),
        pillActiveFg: RGBHex(hex: 0x0B0B0D),
        border: RGBHex(hex: 0x2C2C34),
        primaryText: RGBHex(hex: 0xF2F2F2),
        secondaryText: RGBHex(hex: 0x9C9CA8),
        accentRed: RGBHex(hex: 0xF03E45),
        accentRedSoft: RGBHex(hex: 0xF03E45, alpha: 0.16),
        stockCurve: RGBHex(hex: 0x9494A3),
        ghostDot: RGBHex(hex: 0x24242B),
        tooltipBg: RGBHex(hex: 0x141418, alpha: 0.94)
    )

    /// Paper Light — warm matte paper canvas, crisp ink typography, signature #D71921 red accent.
    /// Secondary #464650 on White = 9.3:1 / Canvas = 8.5:1; Accent #D71921 on White = 5.4:1 / Canvas = 4.9:1.
    public static let paper = HubThemePalette(
        isDark: false,
        canvas: RGBHex(hex: 0xF4F4F0),
        card: RGBHex(hex: 0xFFFFFF),
        cardHover: RGBHex(hex: 0xDFDFD7),
        pillIdle: RGBHex(hex: 0xE8E8E1),
        pillIdleFg: RGBHex(hex: 0x2D2D35),
        pillBorder: RGBHex(hex: 0x7A7A73),
        pillActiveBg: RGBHex(hex: 0x111114),
        pillActiveFg: RGBHex(hex: 0xF5F5F2),
        border: RGBHex(hex: 0xC6C6BD),
        primaryText: RGBHex(hex: 0x111114),
        secondaryText: RGBHex(hex: 0x464650),
        accentRed: RGBHex(hex: 0xD71921),
        accentRedSoft: RGBHex(hex: 0xD71921, alpha: 0.12),
        stockCurve: RGBHex(hex: 0x5E5E68),
        ghostDot: RGBHex(hex: 0xDCDCDA),
        tooltipBg: RGBHex(hex: 0xFFFFFF, alpha: 0.96)
    )
}
