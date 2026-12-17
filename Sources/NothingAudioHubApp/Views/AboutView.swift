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
            VStack(alignment: .leading, spacing: 6) {
                DotMatrixText(
                    text: "NOTHING AUDIO HUB",
                    dotSize: 2.8,
                    dotSpacing: 1.2,
                    charSpacing: 4.5,
                    foreground: palette.primaryText.color,
                    ghostDotColor: palette.ghostDot.color,
                    accessibilityText: "Nothing Audio Hub"
                )

                HStack(spacing: 8) {
                    Text("macOS v\(AppController.appVersion)")
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.accentRed.color)
                    Text("·")
                        .foregroundStyle(palette.secondaryText.color)
                    Text("MRSOLDZ.STUDIO")
                        .font(.system(size: 11, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText.color)
                }
            }

            Divider().overlay(palette.border.color)

            VStack(alignment: .leading, spacing: 8) {
                Text("Free, unofficial community companion for macOS built with native Swift, IOBluetooth RFCOMM, and Core Audio Process Taps (no virtual audio driver).")
                    .font(.system(size: 12))
                    .foregroundStyle(palette.primaryText.color)
                    .fixedSize(horizontal: false, vertical: true)

                Text("Not affiliated with, endorsed by, or sponsored by Nothing Technology Limited. Acoustic baselines and 15 community presets are derived from SoundGuys B&K 5128 lab measurements.")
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
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(PillButtonStyle(palette: palette, isActive: false))
                    .accessibilityLabel("Open diagnostic log file")

                    Button {
                        controller.revealDiagnosticLogInFinder()
                    } label: {
                        Label("Reveal in Finder", systemImage: "folder")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(PillButtonStyle(palette: palette, isActive: false))

                    Spacer()

                    Button {
                        controller.openSupportLink()
                    } label: {
                        Label("Buy Me a Coffee", systemImage: "cup.and.saucer.fill")
                            .font(.system(size: 11, weight: .semibold))
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(PillButtonStyle(palette: palette, isActive: true, isAccent: true))
                    .help("https://buymeacoffee.com/mrsoldzstudio")
                    .accessibilityLabel("Support MRSOLDZ.STUDIO on Buy Me a Coffee")
                }
            }
        }
        .padding(18)
        .frame(width: 440)
        .background(palette.canvas.color)
        .preferredColorScheme(controller.themePreference == .system ? nil : palette.preferredColorScheme)
    }
}
