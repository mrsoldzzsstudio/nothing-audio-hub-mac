import Foundation

/// Generates Equalizer APO-compatible `.txt` parametric EQ profiles and
/// copy-ready Nothing X mobile 8-band Advanced EQ specs.
public enum PresetExporter {
    public static func toApoFilterType(_ type: PeqFilterType) -> String {
        switch type {
        case .PK: return "PK"
        case .LS: return "LSC"
        case .HS: return "HSC"
        }
    }

    public static func generateEqualizerApoTxt(
        device: DeviceProfile,
        presetName: String,
        bands: [PeqBand],
        acousticDescription: String? = nil,
        preampOverrideDb: Double? = nil
    ) -> String {
        let locale = Locale(identifier: "en_US_POSIX")
        var preampDb = preampOverrideDb ?? BiquadCalculator.computeRequiredPreampDb(bands: bands)
        if preampDb > 0.0 { preampDb = 0.0 }

        var lines: [String] = [
            "# =====================================================================",
            "# NOTHING AUDIO HUB macOS — Parametric EQ Profile (Equalizer APO .txt)",
            "# Author: MRSOLDZ.STUDIO (Independent Community Project)",
            "# Device: \(device.name) (\(device.formFactor) | \(device.driverSpec))",
            "# Preset: \(presetName)",
        ]
        if let desc = acousticDescription, !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("# Acoustic Target: \(desc)")
        }
        lines.append(String(format: "# Baseline: SoundGuys B&K 5128 Lab Measurement (Score %.1f/10)", locale: locale, device.soundGuysScore))
        lines.append("# =====================================================================")
        lines.append(String(format: "Preamp: %.1f dB", locale: locale, preampDb))

        for (i, b) in bands.enumerated() {
            let apoType = toApoFilterType(b.filterType)
            let fcStr: String
            if b.frequencyHz >= 100.0 && abs(b.frequencyHz - b.frequencyHz.rounded()) < 1e-6 {
                fcStr = String(format: "%.0f", locale: locale, b.frequencyHz.rounded())
            } else if abs(b.frequencyHz - b.frequencyHz.rounded()) < 1e-6 {
                fcStr = String(format: "%.0f", locale: locale, b.frequencyHz.rounded())
            } else {
                fcStr = String(format: "%.1f", locale: locale, b.frequencyHz)
            }
            let gainStr = String(format: "%.1f", locale: locale, b.gainDb)
            let qStr = String(format: "%.2f", locale: locale, b.q)
            lines.append("Filter \(i + 1): ON \(apoType) Fc \(fcStr) Hz Gain \(gainStr) dB Q \(qStr)")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    public static func formatNothingXSpec(
        device: DeviceProfile,
        presetName: String,
        bands: [PeqBand],
        acousticDescription: String? = nil
    ) -> String {
        let locale = Locale(identifier: "en_US_POSIX")
        let preampDb = BiquadCalculator.computeRequiredPreampDb(bands: bands)

        var lines: [String] = [
            "NOTHING AUDIO HUB — Nothing X 8-Band Advanced EQ Spec",
            "Device : \(device.name)",
            "Preset : \(presetName)",
        ]
        if let desc = acousticDescription, !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("Notes  : \(desc)")
        }
        lines.append(String(format: "Preamp : %.1f dB (recommended headroom)", locale: locale, preampDb))
        lines.append(String(repeating: "-", count: 58))
        lines.append("BAND | TYPE |   FREQ (Hz) |  GAIN (dB) |     Q FACTOR")
        lines.append(String(repeating: "-", count: 58))

        for (i, b) in bands.enumerated() {
            let typeLabel = b.filterType.rawValue.padding(toLength: 4, withPad: " ", startingAt: 0)
            let freqVal = abs(b.frequencyHz - b.frequencyHz.rounded()) < 1e-6
                ? String(format: "%.0f", locale: locale, b.frequencyHz.rounded())
                : String(format: "%.1f", locale: locale, b.frequencyHz)
            let freqPad = String(repeating: " ", count: max(0, 8 - freqVal.count)) + freqVal
            let gainSign = b.gainDb >= 0 ? "+" : ""
            let gainVal = gainSign + String(format: "%.1f", locale: locale, b.gainDb)
            let gainPad = String(repeating: " ", count: max(0, 7 - gainVal.count)) + gainVal
            let qVal = String(format: "%.2f", locale: locale, b.q)
            let qPad = String(repeating: " ", count: max(0, 8 - qVal.count)) + qVal
            let bandStr = String(format: "%2d", i + 1)
            lines.append("  \(bandStr) | \(typeLabel) | \(freqPad) Hz | \(gainPad) dB | \(qPad)")
        }

        lines.append(String(repeating: "-", count: 58))
        lines.append("Tip: In Nothing X -> Equalizer -> Advanced, enter each band's Frequency, Gain, and Q.")
        lines.append("MRSOLDZ.STUDIO — SoundGuys B&K 5128 Lab Calibrated.")
        return lines.joined(separator: "\n") + "\n"
    }

    public static func suggestedFileName(device: DeviceProfile, presetName: String) -> String {
        let slug = presetName
            .lowercased()
            .replacingOccurrences(of: "[^a-z0-9]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        return "nothing-\(device.id)_\(slug.isEmpty ? "custom" : slug).txt"
    }
}
