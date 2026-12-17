import NothingAudioHubCore
import SwiftUI

enum PopoverPage: Equatable {
    case overview
    case peqEditor
}

struct PopoverRootView: View {
    @ObservedObject var controller: AppController
    let onOpenAbout: () -> Void
    let onQuit: () -> Void
    let onPopoverSizeChange: (NSSize) -> Void

    @Environment(\.colorScheme) private var systemColorScheme

    private var palette: HubThemePalette {
        HubThemePalette.resolve(preference: controller.themePreference, systemColorScheme: systemColorScheme)
    }

    private var targetSize: NSSize {
        switch controller.activePage {
        case .overview:
            return NSSize(width: 376, height: 620)
        case .peqEditor:
            return NSSize(width: 540, height: 670)
        }
    }

    var body: some View {
        ZStack {
            palette.canvas.color.ignoresSafeArea()

            Group {
                switch controller.activePage {
                case .overview:
                    OverviewView(
                        controller: controller,
                        palette: palette,
                        onOpenPeq: { navigate(to: .peqEditor) },
                        onOpenAbout: onOpenAbout,
                        onQuit: onQuit
                    )
                case .peqEditor:
                    PeqDetailView(
                        controller: controller,
                        palette: palette,
                        onBack: { navigate(to: .overview) }
                    )
                }
            }
        }
        .frame(width: targetSize.width, height: targetSize.height)
        .preferredColorScheme(controller.themePreference == .system ? nil : palette.preferredColorScheme)
        .onAppear {
            onPopoverSizeChange(targetSize)
        }
    }

    private func navigate(to next: PopoverPage) {
        controller.activePage = next
        controller.graphHoverLocation = nil
        onPopoverSizeChange(targetSize)
    }
}

/// Shared honest notice banner (never overlays or clips graph axes).
struct NoticeBannerView: View {
    let palette: HubThemePalette
    let title: String
    let message: String
    let isWarning: Bool
    var actionTitle: String? = nil
    var onAction: (() -> Void)? = nil

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Circle()
                .fill(isWarning ? palette.accentRed.color : palette.secondaryText.color)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(isWarning ? palette.accentRed.color : palette.secondaryText.color)
                Text(message)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.primaryText.color)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            if let actionTitle, let onAction {
                Button(actionTitle, action: onAction)
                    .font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .buttonStyle(PillButtonStyle(palette: palette, isActive: true, isAccent: isWarning))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(isWarning ? palette.accentRedSoft.color : palette.pillIdle.color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(isWarning ? palette.accentRed.color.opacity(0.6) : palette.border.color, lineWidth: 1)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(message)")
    }
}
