import NothingAudioHubCore
import SwiftUI

/// Level 1 Compact Popover View: Model selector, honest notice, single dot-matrix battery readout,
/// Noise Control + Wear Detect + Low Latency, System EQ toggle + Preset picker, and compact footer.
struct OverviewView: View {
    @ObservedObject var controller: AppController
    let palette: HubThemePalette
    let onOpenPeq: () -> Void
    let onOpenAbout: () -> Void
    let onQuit: () -> Void

    private var offline: Bool {
        !controller.isHardwareConnected
    }

    var body: some View {
        VStack(spacing: 10) {
            headerBar

            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 10) {
                    activeNoticeBanner
                    batteryCard
                    noiseControlCard
                    eqAndPresetsCard
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 2)
            }

            footerBar
        }
        .padding(.top, 10)
        .padding(.bottom, 10)
    }

    // MARK: - Header & Model Picker

    private var headerBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    DotMatrixText(
                        text: "NOTHING HUB",
                        dotSize: 1.9,
                        dotSpacing: 0.9,
                        charSpacing: 3.0,
                        foreground: palette.primaryText.color,
                        accessibilityText: "Nothing Audio Hub"
                    )
                    Text("MRSOLDZ.STUDIO")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText.color)
                }

                Spacer()

                statusPill

                Button {
                    controller.reconnectNow()
                } label: {
                    Image(systemName: controller.isProbingBluetooth ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(PillButtonStyle(palette: palette, isActive: false))
                .help("Reconnect / Refresh Device")
                .accessibilityLabel("Reconnect to headphone")

                Button(action: onOpenAbout) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 12, weight: .medium))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(PillButtonStyle(palette: palette, isActive: false))
                .help("About Nothing Audio Hub")
                .accessibilityLabel("About Nothing Audio Hub")
            }

            // 3 Flagship Models selector with explicit BETA & UNTESTED badges
            HStack(spacing: 6) {
                modelPill(.headphone1, shortLabel: "HP (1)", badge: nil)
                modelPill(.headphone1Pro, shortLabel: "HP (1) PRO", badge: "BETA")
                modelPill(.ear3, shortLabel: "EAR (3)", badge: "UNTESTED")
            }
        }
        .padding(.horizontal, 12)
    }

    private func modelPill(_ model: DeviceModelId, shortLabel: String, badge: String?) -> some View {
        let selected = controller.selectedModel == model
        return Button {
            controller.selectModel(model)
        } label: {
            HStack(spacing: 4) {
                Text(shortLabel)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                if let badge {
                    Text(badge)
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(
                            Capsule()
                                .fill(selected ? palette.accentRed.color : palette.border.color.opacity(0.7))
                        )
                        .foregroundStyle(selected ? Color.white : palette.primaryText.color)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
        .buttonStyle(PillButtonStyle(palette: palette, isActive: selected))
        .accessibilityLabel(badge != nil ? "\(model.displayName), \(badge!)" : model.displayName)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var statusPill: some View {
        let connected = controller.isHardwareConnected
        let label = ConnectionGuard.formatTransportPill(controller.deviceState)
        return HStack(spacing: 5) {
            Circle()
                .fill(connected ? palette.accentRed.color : palette.secondaryText.color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(connected ? palette.primaryText.color : palette.secondaryText.color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            Capsule().fill(palette.pillIdle.color)
        )
        .overlay(
            Capsule().strokeBorder(palette.border.color, lineWidth: 1)
        )
        .accessibilityLabel("Connection status: \(connected ? "Connected via \(label)" : label)")
    }

    // MARK: - Honest Notice Banner

    @ViewBuilder
    private var activeNoticeBanner: some View {
        if controller.isTapPermissionDenied {
            NoticeBannerView(
                palette: palette,
                title: "AUDIO CAPTURE PERMISSION",
                message: "Allow Nothing Audio Hub under Privacy & Security → System Audio Recording Only to enable system EQ.",
                isWarning: true,
                actionTitle: "Settings",
                onAction: { controller.openAudioCapturePrivacySettings() }
            )
        } else if controller.connectionNotice.isVisible {
            let notice = controller.connectionNotice
            NoticeBannerView(
                palette: palette,
                title: notice.title,
                message: notice.message,
                isWarning: notice.severity == .warning
            )
        }
    }

    // MARK: - Single Battery Hero Card (One Battery Readout Only)

    private var batteryCard: some View {
        let battery = controller.deviceState.battery
        let headline = controller.isHardwareConnected ? battery.formatHeadline() : "-"
        let fw = controller.isHardwareConnected || controller.deviceState.usbCAudioActive
            ? controller.deviceState.firmwareVersion
            : "-"
        let spokenBattery = controller.isHardwareConnected
            ? (battery.headlinePercent.map { "\($0) percent\(battery.isCharging ? ", charging" : "")" } ?? "Unavailable")
            : "Not connected"

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 6) {
                Text("BATTERY")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)

                HStack(alignment: .center, spacing: 8) {
                    DotMatrixText(
                        text: headline,
                        dotSize: 3.4,
                        dotSpacing: 1.5,
                        charSpacing: 6.0,
                        foreground: controller.isHardwareConnected ? palette.primaryText.color : palette.secondaryText.color,
                        ghostDotColor: palette.ghostDot.color,
                        accessibilityText: "Battery \(spokenBattery)"
                    )

                    if controller.isHardwareConnected && battery.isCharging {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(palette.accentRed.color)
                            .accessibilityLabel("Charging")
                    }
                }
            }

            Spacer()

            VStack(alignment: .trailing, spacing: 4) {
                Text(controller.selectedModel.displayName)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(palette.primaryText.color)
                    .lineLimit(1)

                Text("FW \(fw)")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)
                    .accessibilityLabel("Firmware \(fw == "-" ? "unavailable" : fw)")

                if controller.isHardwareConnected && battery.hasSeparateBuds {
                    Text(battery.formatDetail())
                        .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(palette.secondaryText.color)
                }
            }
        }
        .hubCard(palette)
    }

    // MARK: - Noise Control & Hardware Toggles (Visibly Disabled When Offline)

    private var noiseControlCard: some View {
        let mode = controller.deviceState.noiseControl
        let strength = controller.deviceState.ancStrength
        let transparencyLocked = ConnectionGuard.isControlLockedByFlatEqSwitch(controller.deviceState, requestedMode: .transparency)

        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("NOISE CONTROL")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)
                Spacer()
                if offline {
                    Text("OFFLINE")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText.color)
                }
            }

            HStack(spacing: 6) {
                noiseModeButton(.anc, label: "ANC", active: !offline && mode == .anc, disabled: offline)
                noiseModeButton(.transparency, label: "TRANSPARENCY", active: !offline && mode == .transparency, disabled: offline || transparencyLocked)
                noiseModeButton(.off, label: "OFF", active: !offline && mode == .off, disabled: offline)
            }

            // ANC Level sub-row (High / Mid / Low / Adaptive)
            HStack(spacing: 6) {
                ForEach(AncLevel.allCases, id: \.self) { level in
                    let isSelected = !offline && mode == .anc && strength == level
                    Button {
                        controller.setNoiseControl(mode: .anc, level: level)
                    } label: {
                        Text(level.rawValue.uppercased())
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 5)
                    }
                    .buttonStyle(PillButtonStyle(
                        palette: palette,
                        isActive: isSelected,
                        isAccent: false,
                        isDisabled: offline
                    ))
                    .disabled(offline)
                    .accessibilityLabel("ANC Level \(level.rawValue)")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            Divider().overlay(palette.border.color)

            // Wear Detect & Low Latency toggles (visibly disabled offline)
            HStack(spacing: 12) {
                hardwareToggleRow(
                    title: "Wear Detect",
                    isOn: Binding(
                        get: { controller.deviceState.inEarDetectionEnabled },
                        set: { controller.setWearDetect($0) }
                    )
                )

                Divider()
                    .frame(height: 16)
                    .overlay(palette.border.color)

                hardwareToggleRow(
                    title: "Low Latency",
                    isOn: Binding(
                        get: { controller.deviceState.lowLatencyEnabled },
                        set: { controller.setLowLatency($0) }
                    )
                )
            }
        }
        .hubCard(palette)
    }

    private func noiseModeButton(_ mode: NoiseControlMode, label: String, active: Bool, disabled: Bool) -> some View {
        Button {
            controller.setNoiseControl(mode: mode)
        } label: {
            Text(label)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 7)
        }
        .buttonStyle(PillButtonStyle(palette: palette, isActive: active, isAccent: active && mode == .anc, isDisabled: disabled))
        .disabled(disabled)
        .accessibilityLabel("Noise control \(label)")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func hardwareToggleRow(title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(offline ? palette.secondaryText.color : palette.primaryText.color)
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .tint(palette.accentRed.color)
        .disabled(offline)
        .opacity(offline ? 0.45 : 1.0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel(title)
        .accessibilityValue(offline ? "Unavailable offline" : (isOn.wrappedValue ? "On" : "Off"))
    }

    // MARK: - System EQ & Preset Picker Card

    private var eqAndPresetsCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SYSTEM EQ")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText.color)
                    Text(controller.eqStatusSubtitle)
                        .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                        .foregroundStyle(controller.tapEngineState.isRunning ? palette.accentRed.color : palette.secondaryText.color)
                }

                Spacer()

                Toggle("System EQ", isOn: Binding(
                    get: { controller.isEqEnabled },
                    set: { controller.setEqEnabled($0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(palette.accentRed.color)
                .accessibilityLabel("Enable System-Wide EQ")
            }

            // 5 Community Presets for selected model
            VStack(spacing: 5) {
                ForEach(controller.communityPresets) { preset in
                    let isSelected = controller.selectedPresetId == preset.id
                    Button {
                        controller.selectCommunityPreset(preset)
                    } label: {
                        HStack(spacing: 8) {
                            Text(preset.code)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(isSelected ? (palette.isDark ? palette.pillActiveFg.color : palette.pillActiveFg.color) : palette.accentRed.color)
                            Text(preset.name)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                            Spacer()
                            Text(String(format: "%.1f dB", preset.preampDb))
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .opacity(0.8)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    }
                    .buttonStyle(PillButtonStyle(palette: palette, isActive: isSelected))
                    .accessibilityLabel("Preset \(preset.displayTitle), preamp \(String(format: "%.1f", preset.preampDb)) decibels")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }

                // Saved user presets for selected model (if any)
                if !controller.userPresetsForSelectedModel.isEmpty {
                    ForEach(controller.userPresetsForSelectedModel) { record in
                        let isSelected = controller.selectedPresetId == "user:\(record.id)"
                        Button {
                            controller.loadUserPreset(record)
                        } label: {
                            HStack(spacing: 8) {
                                Text("USR")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(isSelected ? palette.pillActiveFg.color : palette.accentRed.color)
                                Text(record.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                Spacer()
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                        }
                        .buttonStyle(PillButtonStyle(palette: palette, isActive: isSelected))
                    }
                }
            }

            // Headroom summary + Level 2 PEQ & Graph navigation button
            HStack(spacing: 8) {
                Text(controller.headroomGuardSummary)
                    .font(.system(size: 9, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)

                Spacer()

                Button(action: onOpenPeq) {
                    HStack(spacing: 4) {
                        Text("PEQ & Curve")
                            .font(.system(size: 10.5, weight: .semibold))
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .bold))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                }
                .buttonStyle(PillButtonStyle(palette: palette, isActive: false))
                .accessibilityLabel("Open 8-Band Parametric EQ and Frequency Response Graph")
            }
        }
        .hubCard(palette)
    }

    // MARK: - Compact Footer

    private var footerBar: some View {
        VStack(spacing: 6) {
            if let loginMsg = controller.launchAtLoginMessage {
                Text(loginMsg)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12)
            }

            HStack(spacing: 8) {
                // Theme selector (Auto / Carbon / Paper)
                HStack(spacing: 3) {
                    ForEach(AppThemePreference.allCases, id: \.self) { pref in
                        let selected = controller.themePreference == pref
                        Button(pref.label) {
                            controller.setThemePreference(pref)
                        }
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .buttonStyle(PillButtonStyle(palette: palette, isActive: selected))
                        .accessibilityLabel("Theme \(pref.label)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }

                Spacer()

                Toggle("Launch at Login", isOn: Binding(
                    get: { controller.launchAtLoginEnabled },
                    set: { controller.setLaunchAtLogin($0) }
                ))
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(palette.secondaryText.color)
                .toggleStyle(.checkbox)
                .controlSize(.small)
                .accessibilityLabel("Launch Nothing Audio Hub at Login")

                Button("Quit", action: onQuit)
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .buttonStyle(PillButtonStyle(palette: palette, isActive: false))
                    .keyboardShortcut("q", modifiers: .command)
                    .accessibilityLabel("Quit Nothing Audio Hub")
            }
            .padding(.horizontal, 12)
        }
    }
}
