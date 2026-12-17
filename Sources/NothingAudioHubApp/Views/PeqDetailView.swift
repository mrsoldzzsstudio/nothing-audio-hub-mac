import NothingAudioHubCore
import SwiftUI

/// Level 2 Popover View: Frequency Response Graph (stock B&K 5128 vs corrected EQ output),
/// clip-free preamp headroom readout, interactive 8-band PEQ editor, user preset save/load/delete,
/// and Equalizer APO `.txt` / Nothing X spec export.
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

            // Fixed-height Frequency Response Graph card (never compressed or clipped)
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
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
            }
            .buttonStyle(PillButtonStyle(palette: palette, isActive: false))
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

            Spacer()

            Button("Flat") {
                controller.resetCurrentPresetToFlat()
            }
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .buttonStyle(PillButtonStyle(palette: palette, isActive: false))
            .help("Reset all 8 bands to 0.0 dB flat")

            Button("Copy Spec") {
                controller.copyNothingXSpec()
            }
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .buttonStyle(PillButtonStyle(palette: palette, isActive: false))
            .help("Copy 8-band spec for Nothing X mobile Advanced EQ")

            Button("Export .txt") {
                controller.exportCurrentPresetTxt()
            }
            .font(.system(size: 10, weight: .semibold))
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .buttonStyle(PillButtonStyle(palette: palette, isActive: true))
            .help("Export Equalizer APO .txt file")
        }
        .padding(.horizontal, 12)
    }

    // MARK: - Frequency Response Graph Card

    private var graphCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 12) {
                Text("FREQUENCY RESPONSE · 20 HZ – 20 KHZ")
                    .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)

                Spacer()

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
                        .fill(palette.accentRed.color)
                        .frame(width: 12, height: 2.0)
                    Text("EQ Output")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(palette.primaryText.color)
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
                HStack(spacing: 4) {
                    Text("BUF")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(palette.secondaryText.color)
                    ForEach([UInt32(256), UInt32(512)], id: \.self) { size in
                        let active = controller.bufferFrameSize == size
                        Button("\(size)") {
                            controller.setBufferFrameSize(size)
                        }
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .buttonStyle(PillButtonStyle(palette: palette, isActive: active))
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
                    .frame(width: 34)
                    .padding(.vertical, 3)
                    .background(RoundedRectangle(cornerRadius: 5).fill(palette.pillIdle.color))
                    .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(palette.pillBorder.color, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .frame(width: 38)
            .accessibilityLabel("Band \(index + 1) filter type")

            // Frequency input + nudge
            HStack(spacing: 2) {
                TextField(
                    "Hz",
                    value: Binding(
                        get: { Int(band.frequencyHz.rounded()) },
                        set: { val in controller.updateBand(at: index) { $0.frequencyHz = Double(val) } }
                    ),
                    format: .number.grouping(.never)
                )
                .textFieldStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(palette.primaryText.color)
                .multilineTextAlignment(.trailing)
                .frame(width: 46)
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(palette.pillIdle.color))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(palette.border.color, lineWidth: 1))
                .accessibilityLabel("Band \(index + 1) frequency in Hertz")

                Text("Hz")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)
            }

            // Gain slider (-12 to +12 dB)
            Slider(
                value: Binding(
                    get: { band.gainDb },
                    set: { val in
                        let stepped = (val * 10.0).rounded() / 10.0
                        controller.updateBand(at: index) { $0.gainDb = stepped }
                    }
                ),
                in: -12.0...12.0
            )
            .tint(palette.accentRed.color)
            .controlSize(.mini)
            .accessibilityLabel("Band \(index + 1) gain")
            .accessibilityValue(String(format: "%+.1f decibels", band.gainDb))

            Text(String(format: "%+.1f", band.gainDb))
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(abs(band.gainDb) < 0.05 ? palette.secondaryText.color : palette.primaryText.color)
                .frame(width: 40, alignment: .trailing)

            // Q factor numeric input
            HStack(spacing: 2) {
                Text("Q")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundStyle(palette.secondaryText.color)
                TextField(
                    "Q",
                    value: Binding(
                        get: { band.q },
                        set: { val in controller.updateBand(at: index) { $0.q = val } }
                    ),
                    format: .number.precision(.fractionLength(2))
                )
                .textFieldStyle(.plain)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(palette.primaryText.color)
                .multilineTextAlignment(.trailing)
                .frame(width: 38)
                .padding(.horizontal, 4)
                .padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 5).fill(palette.pillIdle.color))
                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(palette.border.color, lineWidth: 1))
                .accessibilityLabel("Band \(index + 1) Q factor")
            }
        }
    }

    // MARK: - User Presets Save / Load / Delete

    private var userPresetsCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("USER PRESETS")
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(palette.secondaryText.color)

            HStack(spacing: 8) {
                TextField("Preset name (e.g. LATE NIGHT)", text: $controller.newPresetName)
                    .textFieldStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(palette.primaryText.color)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7).fill(palette.pillIdle.color))
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(palette.pillBorder.color, lineWidth: 1))
                    .onSubmit {
                        saveEnteredPreset()
                    }
                    .accessibilityLabel("New user preset name")

                Button("Save Preset") {
                    saveEnteredPreset()
                }
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .buttonStyle(PillButtonStyle(palette: palette, isActive: true, isAccent: true))
                .disabled(controller.newPresetName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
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
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                            }
                            .buttonStyle(PillButtonStyle(palette: palette, isActive: isSelected))

                            Button {
                                controller.deleteUserPreset(record)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .frame(width: 26, height: 26)
                            }
                            .buttonStyle(PillButtonStyle(palette: palette, isActive: false))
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
