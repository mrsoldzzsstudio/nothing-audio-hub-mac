import NothingAudioHubCore
import SwiftUI

/// Level 2 Popover View: Frequency Response Graph (stock B&K 5128 vs corrected EQ output),
/// System EQ A/B toggle, clip-free preamp headroom readout, interactive 8-band PEQ editor,
/// user preset save/load/delete, and Equalizer APO `.txt` / Nothing X spec export.
struct PeqDetailView: View {
    @ObservedObject var controller: AppController
    let palette: HubThemePalette
    let onBack: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            topNavBar

            // Dedicated notice banner slot ABOVE the graph so graph axis labels are NEVER clipped!
            if controller.isTapPermissionDenied {
                NoticeBannerView(
                    palette: palette,
                    title: "AUDIO CAPTURE PERMISSION",
                    message: "Allow Nothing Audio Hub under System Audio Recording Only to hear live EQ.",
                    isWarning: true,
                    actionTitle: "Settings",
                    onAction: { controller.openAudioCapturePrivacySettings() }
                )
                .padding(.horizontal, 12)
            } else if controller.connectionNotice.isVisible {
                let notice = controller.connectionNotice
                NoticeBannerView(
                    palette: palette,
                    title: notice.title,
                    message: notice.message,
                    isWarning: notice.severity == .warning
                )
                .padding(.horizontal, 12)
            }

            if let feedback = controller.transientFeedback {
                Text(feedback)
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(palette.accentRed.color)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
            }

            // Fixed-height Frequency Response Graph card (with System EQ A/B comparison toggle)
            graphCard
                .padding(.horizontal, 12)

            // Scrollable 8-Band PEQ editor + User Presets manager
            ScrollView(.vertical, showsIndicators: true) {
                VStack(spacing: 10) {
                    bandsEditorCard
                    userPresetsCard
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
        }
        .padding(.top, 10)
    }

    // MARK: - Top Navigation Bar

    private var topNavBar: some View {
        HStack(spacing: 8) {
            Button(action: onBack) {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 10, weight: .bold))
                    Text("Overview")
                        .font(.system(size: 11, weight: .semibold))
                }
            }
            .buttonStyle(PillButtonStyle(
                palette: palette,
                isActive: false,
                horizontalPadding: 10,
                verticalPadding: 5,
                minHeight: 26
            ))
            .keyboardShortcut(.escape, modifiers: [])
            .accessibilityLabel("Back to Overview")

            VStack(alignment: .leading, spacing: 1) {
                Text(controller.activePresetTitle)
                    .font(.system(size: 11.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.primaryText.color)
                    .lineLimit(1)
                Text(controller.selectedModel.displayName)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(palette.secondaryText.color)
            }

            Spacer(minLength: 4)

            Button("Flat") {
                controller.resetCurrentPresetToFlat()
            }
            .font(.system(size: 10.5, weight: .semibold))
            .buttonStyle(PillButtonStyle(
                palette: palette,
                isActive: false,
                horizontalPadding: 10,
                verticalPadding: 5,
                minHeight: 26
            ))
            .help("Reset all 8 bands to 0.0 dB flat")

            Button("Copy Spec") {
                controller.copyNothingXSpec()
            }
            .font(.system(size: 10.5, weight: .semibold))
            .buttonStyle(PillButtonStyle(
                palette: palette,
                isActive: false,
                horizontalPadding: 10,
                verticalPadding: 5,
                minHeight: 26
            ))
            .help("Copy 8-band spec for Nothing X mobile Advanced EQ")

            Button("Export .txt") {
                controller.exportCurrentPresetTxt()
            }
            .font(.system(size: 10.5, weight: .semibold))
            .buttonStyle(PillButtonStyle(
                palette: palette,
                isActive: true,
                horizontalPadding: 10,
                verticalPadding: 5,
                minHeight: 26
            ))
            .help("Export Equalizer APO .txt file")
        }
        .padding(.horizontal, 12)
    }

    // MARK: - Frequency Response Graph Card + System EQ A/B Toggle

    private var graphCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            // System EQ A/B comparison bar
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Toggle("System EQ", isOn: Binding(
                        get: { controller.isEqEnabled },
                        set: { controller.setEqEnabled($0) }
                    ))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .tint(palette.accentRed.color)
                    .accessibilityLabel("Toggle System EQ for A/B comparison")

                    Text("SYSTEM EQ")
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.primaryText.color)

                    Text(controller.isEqEnabled ? controller.eqStatusSubtitle : "Bypassed (A/B)")
                        .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                        .foregroundStyle(
                            controller.isEqEnabled
                                ? (controller.tapEngineState.isRunning ? palette.accentRed.color : palette.primaryText.color)
                                : palette.secondaryText.color
                        )
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 10) {
                    HStack(spacing: 4) {
                        Rectangle()
                            .fill(palette.stockCurve.color)
                            .frame(width: 12, height: 1.5)
                        Text("Stock")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(palette.secondaryText.color)
                    }

                    HStack(spacing: 4) {
                        Rectangle()
                            .fill(palette.accentRed.color.opacity(controller.isEqEnabled ? 1.0 : 0.45))
                            .frame(width: 12, height: 2.0)
                        Text("EQ Output")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(controller.isEqEnabled ? palette.primaryText.color : palette.secondaryText.color)
                    }
                }
            }

            FrequencyResponseGraph(
                samples: controller.curveSamples,
                bands: controller.activeBands,
                palette: palette,
                showBandNodes: true,
                accessibilitySummary: "Frequency response graph for \(controller.selectedModel.displayName), preset \(controller.activePresetTitle), \(controller.headroomGuardSummary)",
                hoverLocation: $controller.graphHoverLocation
            )
            .frame(height: 184)

            HStack(spacing: 8) {
                Text(controller.headroomGuardSummary)
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.primaryText.color)

                Spacer()

                // Buffer latency toggle (256f ~13ms low-latency vs 512f ~27ms power-saver)
                HStack(spacing: 5) {
                    Text("BUF")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText.color)
                    ForEach([UInt32(256), UInt32(512)], id: \.self) { size in
                        let active = controller.bufferFrameSize == size
                        Button("\(size)") {
                            controller.setBufferFrameSize(size)
                        }
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .buttonStyle(PillButtonStyle(
                            palette: palette,
                            isActive: active,
                            horizontalPadding: 9,
                            verticalPadding: 4,
                            minHeight: 24
                        ))
                        .help(size == 256 ? "256 frames (~13 ms added latency, best video lip sync)" : "512 frames (~27 ms added latency, lower wakeup rate)")
                        .accessibilityLabel("Buffer size \(size) frames")
                    }
                }
            }
        }
        .hubCard(palette, padding: 10)
    }

    // MARK: - 8-Band Parametric EQ Editor

    private var bandsEditorCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("8-BAND PARAMETRIC EQ")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)
                Spacer()
                Text("TYPE · FREQ (HZ) · GAIN (dB) · Q")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)
            }

            ForEach(Array(controller.activeBands.enumerated()), id: \.offset) { idx, band in
                bandRow(index: idx, band: band)
                if idx < controller.activeBands.count - 1 {
                    Divider().overlay(palette.border.color.opacity(0.6))
                }
            }
        }
        .hubCard(palette, padding: 10)
    }

    private func bandRow(index: Int, band: PeqBand) -> some View {
        HStack(spacing: 8) {
            Text(String(format: "%02d", index + 1))
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(palette.secondaryText.color)
                .frame(width: 18, alignment: .leading)

            // Filter type cycler (PK / LS / HS)
            Menu {
                ForEach(PeqFilterType.allCases, id: \.self) { filterType in
                    Button(filterType.rawValue) {
                        controller.updateBand(at: index) { $0.filterType = filterType }
                    }
                }
            } label: {
                Text(band.filterType.rawValue)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.primaryText.color)
            }
            .menuStyle(.borderlessButton)
            .padding(.horizontal, 6)
            .frame(width: 48, height: 24)
            .background(RoundedRectangle(cornerRadius: 6).fill(palette.pillIdle.color))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(palette.pillBorder.color, lineWidth: 1))
            .accessibilityLabel("Band \(index + 1) filter type")

            // Frequency input
            HStack(spacing: 3) {
                TextField(
                    "Hz",
                    value: Binding(
                        get: { Int(band.frequencyHz.rounded()) },
                        set: { val in controller.updateBand(at: index) { $0.frequencyHz = Double(val) } }
                    ),
                    format: .number.grouping(.never).locale(PosixFormat.locale)
                )
                .textFieldStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(palette.primaryText.color)
                .multilineTextAlignment(.trailing)
                .frame(width: 48, height: 22)
                .padding(.horizontal, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(palette.pillIdle.color))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(palette.border.color, lineWidth: 1))
                .accessibilityLabel("Band \(index + 1) frequency in Hertz")

                Text("Hz")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)
            }

            // Gain slider (-12 to +12 dB, center-zero bipolar fill from 0 dB toward thumb)
            CenterZeroGainSlider(
                value: Binding(
                    get: { band.gainDb },
                    set: { val in
                        let stepped = (val * 10.0).rounded() / 10.0
                        controller.updateBand(at: index) { $0.gainDb = stepped }
                    }
                ),
                in: -12.0...12.0,
                step: 0.1,
                palette: palette,
                accessibilityLabel: "Band \(index + 1) gain",
                accessibilityValueText: "\(PosixFormat.signedF1(band.gainDb)) decibels"
            )

            Text(PosixFormat.signedF1(band.gainDb))
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(abs(band.gainDb) < 0.05 ? palette.secondaryText.color : palette.primaryText.color)
                .frame(width: 42, alignment: .trailing)

            // Q factor numeric input (explicit POSIX dot decimal)
            HStack(spacing: 3) {
                Text("Q")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)
                TextField(
                    "Q",
                    value: Binding(
                        get: { band.q },
                        set: { val in controller.updateBand(at: index) { $0.q = val } }
                    ),
                    format: .number.precision(.fractionLength(2)).locale(PosixFormat.locale)
                )
                .textFieldStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(palette.primaryText.color)
                .multilineTextAlignment(.trailing)
                .frame(width: 40, height: 22)
                .padding(.horizontal, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(palette.pillIdle.color))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(palette.border.color, lineWidth: 1))
                .accessibilityLabel("Band \(index + 1) Q factor")
            }
        }
    }

    // MARK: - User Presets Save / Load / Delete

    private var userPresetsCard: some View {
        let eqOn = controller.isEqEnabled
        let canSave = !controller.newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            Text("USER PRESETS")
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(palette.secondaryText.color)

            HStack(spacing: 8) {
                TextField("Preset name (e.g. LATE NIGHT)", text: $controller.newPresetName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.primaryText.color)
                    .padding(.horizontal, 9)
                    .frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 8).fill(palette.pillIdle.color))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(palette.pillBorder.color, lineWidth: 1))
                    .onSubmit {
                        saveEnteredPreset()
                    }
                    .accessibilityLabel("New user preset name")

                Button("Save Preset") {
                    saveEnteredPreset()
                }
                .font(.system(size: 10.5, weight: .semibold))
                .buttonStyle(PillButtonStyle(
                    palette: palette,
                    isActive: true,
                    isAccent: true,
                    isDisabled: !canSave,
                    horizontalPadding: 12,
                    verticalPadding: 5,
                    minHeight: 28
                ))
                .disabled(!canSave)
            }

            if controller.userPresetsForSelectedModel.isEmpty {
                Text("No saved user presets for \(controller.selectedModel.displayName) yet.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(palette.secondaryText.color)
            } else {
                VStack(spacing: 5) {
                    ForEach(controller.userPresetsForSelectedModel) { record in
                        let isSelected = controller.selectedPresetId == "user:\(record.id)"
                        HStack(spacing: 6) {
                            Button {
                                controller.loadUserPreset(record)
                            } label: {
                                HStack {
                                    Text(record.name)
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                    Spacer()
                                    Text("Load")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .opacity(0.75)
                                }
                            }
                            .buttonStyle(PillButtonStyle(
                                palette: palette,
                                isActive: isSelected && eqOn,
                                isMutedHighlight: isSelected && !eqOn,
                                horizontalPadding: 10,
                                verticalPadding: 5,
                                minHeight: 28,
                                expandWidth: true
                            ))

                            Button {
                                controller.deleteUserPreset(record)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .buttonStyle(PillButtonStyle(
                                palette: palette,
                                isActive: false,
                                horizontalPadding: 0,
                                verticalPadding: 0,
                                minHeight: 28,
                                minWidth: 28
                            ))
                            .help("Delete preset \"\(record.name)\"")
                            .accessibilityLabel("Delete user preset \(record.name)")
                        }
                    }
                }
            }
        }
        .hubCard(palette, padding: 10)
    }

    private func saveEnteredPreset() {
        let name = controller.newPresetName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        controller.saveUserPreset(named: name)
        controller.newPresetName = ""
    }
}
