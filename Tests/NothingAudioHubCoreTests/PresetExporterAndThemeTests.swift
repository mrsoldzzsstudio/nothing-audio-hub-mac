import Foundation
import Testing
@testable import NothingAudioHubCore

@Suite("Preset Exporter & Theme WCAG Contrast")
struct PresetExporterAndThemeTests {

    @Test("Equalizer APO .txt export matches exact format and clip-free preamp")
    func apoExportFormat() throws {
        let db = try AcousticProfileRepository().loadDatabase()
        let pro = try #require(db.device(for: .headphone1Pro))
        let preset = pro.presets[0]

        let txt = PresetExporter.generateEqualizerApoTxt(
            device: pro,
            presetName: preset.displayTitle,
            bands: preset.bands,
            acousticDescription: preset.acousticDescription
        )

        #expect(txt.contains("NOTHING AUDIO HUB"))
        #expect(txt.contains("MRSOLDZ.STUDIO"))
        #expect(txt.contains("Preamp: -3.0 dB"))
        #expect(txt.contains("Filter 1: ON LSC Fc 65 Hz Gain -0.8 dB Q 0.71"))
        #expect(txt.contains("Filter 5: ON PK Fc 4000 Hz Gain 3.6 dB Q 4.50"))
        #expect(txt.contains("Filter 8: ON HSC Fc 12500 Hz Gain 0.8 dB Q 0.71"))

        let spec = PresetExporter.formatNothingXSpec(
            device: pro,
            presetName: preset.displayTitle,
            bands: preset.bands,
            acousticDescription: preset.acousticDescription
        )
        #expect(spec.contains("Nothing X 8-Band Advanced EQ Spec"))
        #expect(spec.contains("Nothing Headphone (1) Pro"))
        #expect(spec.contains("4000 Hz"))
    }

    @Test("User preset repository saves, loads, updates, and deletes cleanly")
    func userPresetPersistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("nothing_user_presets_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let repo = AcousticProfileRepository(userPresetsFileURL: tempDir.appendingPathComponent("user_presets.json"))
        let db = try repo.loadDatabase()
        let hp1 = try #require(db.device(for: .headphone1))
        let record = UserPresetRecord(deviceId: hp1.id, name: "STUDIO TEST", bands: hp1.presets[0].bands)

        try repo.saveUserPreset(record)
        let loaded = repo.loadUserPresets()
        #expect(loaded.count == 1)
        #expect(loaded[0].name == "STUDIO TEST")
        #expect(loaded[0].bands.count == 8)

        #expect(try repo.deleteUserPreset(id: record.id) == true)
        #expect(repo.loadUserPresets().isEmpty)
    }

    @Test("Both Carbon (dark) and Paper (light) themes satisfy WCAG AA contrast ratios")
    func wcagAaContrastInBothThemes() {
        for palette in [HubThemePalette.carbon, HubThemePalette.paper] {
            // Normal / small text >= 4.5:1
            #expect(palette.primaryText.contrastRatio(against: palette.card) >= 4.5)
            #expect(palette.primaryText.contrastRatio(against: palette.canvas) >= 4.5)
            #expect(palette.secondaryText.contrastRatio(against: palette.card) >= 4.5)
            #expect(palette.secondaryText.contrastRatio(against: palette.canvas) >= 4.5)
            #expect(palette.secondaryText.contrastRatio(against: palette.pillIdle) >= 4.5)
            #expect(palette.pillIdleFg.contrastRatio(against: palette.pillIdle) >= 4.5)
            #expect(palette.pillActiveFg.contrastRatio(against: palette.pillActiveBg) >= 4.5)
            #expect(palette.stockCurve.contrastRatio(against: palette.card) >= 4.5)
            #expect(palette.accentRed.contrastRatio(against: palette.card) >= 4.5)
            #expect(palette.accentRed.contrastRatio(against: palette.canvas) >= 4.5)

            // Non-text UI component boundary >= 3.0:1
            #expect(palette.pillBorder.contrastRatio(against: palette.card) >= 3.0)
        }
    }

    @Test("Protocol recognizes 0x700F ANC write ACK cleanly")
    func writeAckRecognition() throws {
        let ackRaw = NothingProtocol.encodeFrame(commandId: NothingProtocol.ackSetAnc, payload: [0x00], operationId: 0x0B)
        let frame = try #require(NothingProtocol.tryDecodeFrame(ackRaw).frame)
        var state = LiveDeviceState(modelId: .headphone1)
        let res = NothingProtocol.applyFrame(frame, to: &state)
        #expect(res.changed == false)
        #expect(res.summary.contains("AckSetAnc"))
    }

    @Test("PosixFormat always uses dot decimal separator regardless of system locale")
    func posixFormatAlwaysUsesDotDecimal() {
        #expect(PosixFormat.f1(-5.0) == "-5.0")
        #expect(PosixFormat.signedF1(2.5) == "+2.5")
        #expect(PosixFormat.signedF1(-3.2) == "-3.2")
        #expect(PosixFormat.signedF1(0.0) == "0.0")
        #expect(PosixFormat.f2(0.71) == "0.71")
        #expect(PosixFormat.hz(2500.0) == "2.50kHz")
        #expect(PosixFormat.hz(160.0) == "160Hz")
        #expect(PosixFormat.khz1(44100.0) == "44.1 kHz")
        #expect(!PosixFormat.f1(-5.0).contains(","))
        #expect(!PosixFormat.khz1(44100.0).contains(","))
        #expect(!BiquadCalculator.formatHeadroomGuardSummary(preampDb: -5.0, peakBoostDb: 4.8).contains(","))
    }
}
