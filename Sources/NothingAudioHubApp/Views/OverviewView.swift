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

            ScrollView(.vertical, showsIndicators: true) {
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
            HStack(spacing: 6) {
                VStack(alignment: .leading, spacing: 2) {
                    DotMatrixText(
                        text: "NOTHING AUDIO HUB",
                        dotSize: 1.45,
                        dotSpacing: 0.70,
                        charSpacing: 2.2,
                        foreground: palette.primaryText.color,
                        accessibilityText: "Nothing Audio Hub"
                    )
                    Text("MRSOLDZ.STUDIO")
                        .font(.system(size: 9, weight: .semibold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText.color)
                }

                Spacer(minLength: 4)

                statusPill

                Button {
                    controller.reconnectNow()
                } label: {
                    Image(systemName: controller.isProbingBluetooth ? "arrow.triangle.2.circlepath" : "arrow.clockwise")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(PillButtonStyle(
                    palette: palette,
                    isActive: false,
                    horizontalPadding: 0,
                    verticalPadding: 0,
                    minHeight: 26,
                    minWidth: 26
                ))
                .help("Reconnect / Refresh Device")
                .accessibilityLabel("Reconnect to headphone")

                Button(action: onOpenAbout) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(PillButtonStyle(
                    palette: palette,
                    isActive: false,
                    horizontalPadding: 0,
                    verticalPadding: 0,
                    minHeight: 26,
                    minWidth: 26
                ))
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
                    .lineLimit(1)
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
        }
        .buttonStyle(PillButtonStyle(
            palette: palette,
            isActive: selected,
            horizontalPadding: 6,
            verticalPadding: 5,
            minHeight: 28,
            expandWidth: true
        ))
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
        .frame(height: 24)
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
        let ancActive = !offline && mode == .anc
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
            // Dimmed when ANC is not selected, while remaining clickable to jump straight to ANC at that level.
            HStack(spacing: 6) {
                ForEach(AncLevel.allCases, id: \.self) { level in
                    let isSelected = strength == level
                    Button {
                        controller.setNoiseControl(mode: .anc, level: level)
                    } label: {
                        Text(level.rawValue.uppercased())
                            .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                            .lineLimit(1)
                    }
                    .buttonStyle(PillButtonStyle(
                        palette: palette,
                        isActive: ancActive && isSelected,
                        isAccent: false,
                        isMutedHighlight: !offline && !ancActive && isSelected,
                        isDisabled: offline,
                        horizontalPadding: 4,
                        verticalPadding: 4,
                        minHeight: 25,
                        expandWidth: true
                    ))
                    .disabled(offline)
                    .accessibilityLabel("ANC Level \(level.rawValue)")
                    .accessibilityAddTraits(ancActive && isSelected ? .isSelected : [])
                }
            }
            .opacity(!offline && !ancActive ? 0.56 : 1.0)

            Divider().overlay(palette.border.color)

            // Wear Detect & Low Latency toggles (neutral off position when offline; never sends/overwrites settings)
            HStack(spacing: 12) {
                hardwareToggleRow(
                    title: "Wear Detect",
                    isOn: Binding(
                        get: { offline ? false : controller.deviceState.inEarDetectionEnabled },
                        set: { newValue in
                            guard !offline else { return }
                            controller.setWearDetect(newValue)
                        }
                    )
                )

                Divider()
                    .frame(height: 16)
                    .overlay(palette.border.color)

                hardwareToggleRow(
                    title: "Low Latency",
                    isOn: Binding(
                        get: { offline ? false : controller.deviceState.lowLatencyEnabled },
                        set: { newValue in
                            guard !offline else { return }
                            controller.setLowLatency(newValue)
                        }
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
                .lineLimit(1)
        }
        .buttonStyle(PillButtonStyle(
            palette: palette,
            isActive: active,
            isAccent: active && mode == .anc,
            isDisabled: disabled,
            horizontalPadding: 6,
            verticalPadding: 6,
            minHeight: 28,
            expandWidth: true
        ))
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
        .tint(offline ? palette.secondaryText.color : palette.accentRed.color)
        .disabled(offline)
        .opacity(offline ? 0.45 : 1.0)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel(title)
        .accessibilityValue(offline ? "Unavailable offline" : (isOn.wrappedValue ? "On" : "Off"))
    }

    // MARK: - System EQ & Preset Picker Card

    private var eqAndPresetsCard: some View {
        let eqOn = controller.isEqEnabled

        return VStack(alignment: .leading, spacing: 9) {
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

            // Community Presets for selected model
            // Highlight is dimmed when EQ is off while keeping presets fully clickable.
            VStack(spacing: 5) {
                ForEach(controller.communityPresets) { preset in
                    let isSelected = controller.selectedPresetId == preset.id
                    let activeHighlight = isSelected && eqOn
                    let mutedHighlight = isSelected && !eqOn
                    let preampText = "\(PosixFormat.f1(preset.preampDb)) dB"

                    Button {
                        controller.selectCommunityPreset(preset)
                    } label: {
                        HStack(spacing: 8) {
                            Text(preset.code)
                                .font(.system(size: 10, weight: .bold, design: .monospaced))
                                .foregroundStyle(
                                    activeHighlight
                                        ? palette.pillActiveFg.color
                                        : palette.accentRed.color.opacity(eqOn ? 1.0 : 0.6)
                                )
                            Text(preset.name)
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                            Spacer()
                            Text(preampText)
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .opacity(0.8)
                        }
                    }
                    .buttonStyle(PillButtonStyle(
                        palette: palette,
                        isActive: activeHighlight,
                        isMutedHighlight: mutedHighlight,
                        horizontalPadding: 10,
                        verticalPadding: 5,
                        minHeight: 28,
                        expandWidth: true
                    ))
                    .opacity(eqOn ? 1.0 : (isSelected ? 0.92 : 0.82))
                    .accessibilityLabel("Preset \(preset.displayTitle), preamp \(PosixFormat.f1(preset.preampDb)) decibels")
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }

                // Saved user presets for selected model (if any)
                if !controller.userPresetsForSelectedModel.isEmpty {
                    ForEach(controller.userPresetsForSelectedModel) { record in
                        let isSelected = controller.selectedPresetId == "user:\(record.id)"
                        let activeHighlight = isSelected && eqOn
                        let mutedHighlight = isSelected && !eqOn

                        Button {
                            controller.loadUserPreset(record)
                        } label: {
                            HStack(spacing: 8) {
                                Text("USR")
                                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                                    .foregroundStyle(
                                        activeHighlight
                                            ? palette.pillActiveFg.color
                                            : palette.accentRed.color.opacity(eqOn ? 1.0 : 0.6)
                                    )
                                Text(record.name)
                                    .font(.system(size: 11, weight: .semibold))
                                    .lineLimit(1)
                                Spacer()
                            }
                        }
                        .buttonStyle(PillButtonStyle(
                            palette: palette,
                            isActive: activeHighlight,
                            isMutedHighlight: mutedHighlight,
                            horizontalPadding: 10,
                            verticalPadding: 5,
                            minHeight: 28,
                            expandWidth: true
                        ))
                        .opacity(eqOn ? 1.0 : (isSelected ? 0.92 : 0.82))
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
                }
                .buttonStyle(PillButtonStyle(
                    palette: palette,
                    isActive: false,
                    horizontalPadding: 10,
                    verticalPadding: 5,
                    minHeight: 26
                ))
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
                HStack(spacing: 4) {
                    ForEach(AppThemePreference.allCases, id: \.self) { pref in
                        let selected = controller.themePreference == pref
                        Button(pref.label) {
                            controller.setThemePreference(pref)
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .buttonStyle(PillButtonStyle(
                            palette: palette,
                            isActive: selected,
                            horizontalPadding: 9,
                            verticalPadding: 4,
                            minHeight: 24
                        ))
                        .accessibilityLabel("Theme \(pref.label)")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }

                Spacer(minLength: 4)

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
                    .buttonStyle(PillButtonStyle(
                        palette: palette,
                        isActive: false,
                        horizontalPadding: 10,
                        verticalPadding: 4,
                        minHeight: 24
                    ))
                    .keyboardShortcut("q", modifiers: .command)
                    .accessibilityLabel("Quit Nothing Audio Hub")
            }
            .padding(.horizontal, 12)
        }
    }
}
