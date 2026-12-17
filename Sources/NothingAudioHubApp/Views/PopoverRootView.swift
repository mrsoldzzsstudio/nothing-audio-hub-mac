import AppKit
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

    static func computeTargetSize(for controller: AppController) -> NSSize {
        let maxScreenHeight: CGFloat = {
            if let screen = NSScreen.main {
                return max(580, screen.visibleFrame.height - 64)
            }
            return 800
        }()

        switch controller.activePage {
        case .overview:
            let extraCommunityPresets = max(0, controller.communityPresets.count - 5)
            var height: CGFloat = 626 + CGFloat(extraCommunityPresets) * 34
            if controller.isTapPermissionDenied {
                height += 86
            } else if controller.connectionNotice.isVisible {
                let noticeLines = controller.connectionNotice.message.components(separatedBy: "\n").count
                height += (noticeLines > 1 ? 78 : 62)
            }
            let extraUserPresets = min(controller.userPresetsForSelectedModel.count, 3)
            if extraUserPresets > 0 {
                height += CGFloat(extraUserPresets) * 34
            }
            if controller.launchAtLoginMessage != nil {
                height += 20
            }
            return NSSize(width: 396, height: min(height, maxScreenHeight))

        case .peqEditor:
            var height: CGFloat = 748
            if controller.hasActiveNoticeBanner {
                height += 68
            }
            if controller.transientFeedback != nil {
                height += 20
            }
            return NSSize(width: 560, height: min(height, maxScreenHeight))
        }
    }

    private var targetSize: NSSize {
        Self.computeTargetSize(for: controller)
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
        .environment(\.locale, PosixFormat.locale)
        .preferredColorScheme(controller.themePreference == .system ? nil : palette.preferredColorScheme)
        .onAppear {
            onPopoverSizeChange(targetSize)
        }
        .onChange(of: targetSize) { _, newSize in
            onPopoverSizeChange(newSize)
        }
    }

    private func navigate(to next: PopoverPage) {
        controller.activePage = next
        controller.graphHoverLocation = nil
        onPopoverSizeChange(Self.computeTargetSize(for: controller))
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
                    .buttonStyle(PillButtonStyle(
                        palette: palette,
                        isActive: true,
                        isAccent: isWarning,
                        horizontalPadding: 10,
                        verticalPadding: 4,
                        minHeight: 24
                    ))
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
