import NothingAudioHubCore
import SwiftUI

struct AboutView: View {
    @ObservedObject var controller: AppController
    @Environment(\.colorScheme) private var systemColorScheme

    private var palette: HubThemePalette {
        HubThemePalette.resolve(preference: controller.themePreference, systemColorScheme: systemColorScheme)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Large centered native vector MRSOLDZ.STUDIO brand showcase + app title
            VStack(spacing: 12) {
                MrsoldzLogoView(palette: palette)
                    .frame(height: 112)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(palette.card.color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(palette.border.color, lineWidth: 1)
                    )

                VStack(spacing: 5) {
                    DotMatrixText(
                        text: "NOTHING AUDIO HUB",
                        dotSize: 2.0,
                        dotSpacing: 0.9,
                        charSpacing: 3.0,
                        foreground: palette.primaryText.color,
                        accessibilityText: "Nothing Audio Hub"
                    )

                    HStack(spacing: 8) {
                        Text("macOS v\(AppController.appVersion)")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundStyle(palette.accentRed.color)
                        Text("·")
                            .foregroundStyle(palette.secondaryText.color)
                        Text("FREE COMMUNITY COMPANION")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(palette.secondaryText.color)
                    }
                }
            }

            Divider().overlay(palette.border.color)

            VStack(alignment: .leading, spacing: 8) {
                Text("Free, unofficial community companion for macOS built with native Swift, IOBluetooth RFCOMM, and Core Audio Process Taps (no virtual audio driver).")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.primaryText.color)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Not affiliated with, endorsed by, or sponsored by Nothing Technology Limited. Acoustic baselines and 16 community presets are derived from SoundGuys B&K 5128 lab measurements.")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Hardware status: Headphone (1) verified on macOS; Headphone (1) Pro marked BETA; Ear (3) marked UNTESTED.")
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Divider().overlay(palette.border.color)

            VStack(alignment: .leading, spacing: 8) {
                Text("DIAGNOSTICS & SUPPORT")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)

                Text("Diagnostic logs exclude Bluetooth MAC addresses and user paths, and record 30-second DSP stability counters while EQ is active.")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText.color)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button {
                        controller.openDiagnosticLog()
                    } label: {
                        Label("Open Log", systemImage: "doc.text")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(PillButtonStyle(
                        palette: palette,
                        isActive: false,
                        horizontalPadding: 12,
                        verticalPadding: 6,
                        minHeight: 28
                    ))
                    .accessibilityLabel("Open diagnostic log file")

                    Button {
                        controller.revealDiagnosticLogInFinder()
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(PillButtonStyle(
                        palette: palette,
                        isActive: false,
                        horizontalPadding: 12,
                        verticalPadding: 6,
                        minHeight: 28
                    ))

                    Spacer()

                    Button {
                        controller.openSupportLink()
                    } label: {
                        Label("Buy Me a Coffee", systemImage: "cup.and.saucer.fill")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .buttonStyle(PillButtonStyle(
                        palette: palette,
                        isActive: true,
                        isAccent: true,
                        horizontalPadding: 12,
                        verticalPadding: 6,
                        minHeight: 28
                    ))
                    .help("https://buymeacoffee.com/mrsoldzstudio")
                    .accessibilityLabel("Support MRSOLDZ.STUDIO on Buy Me a Coffee")
                }
            }
        }
        .padding(18)
        .frame(width: 468)
        .background(palette.canvas.color)
        .environment(\.locale, PosixFormat.locale)
        .preferredColorScheme(controller.themePreference == .system ? nil : palette.preferredColorScheme)
    }
}
