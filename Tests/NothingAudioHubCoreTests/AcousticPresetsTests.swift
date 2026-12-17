import Foundation
import Testing
@testable import NothingAudioHubCore

@Suite("Acoustic Presets & Biquad Math")
struct AcousticPresetsTests {

    @Test("Database contains exactly 3 flagship models and v1.1 schema")
    func databaseSchemaAndModels() throws {
        let db = try AcousticProfileRepository().loadDatabase()
        #expect(db.schemaVersion == "1.1")
        #expect(db.devices.count == 3)
        #expect(db.devices.contains { $0.id == "headphone-1-pro" && $0.hasPhysicalFlatEqSwitch })
        #expect(db.devices.contains { $0.id == "headphone-1" && $0.usbCDisablesBluetoothControl })
        #expect(db.devices.contains { $0.id == "ear-3" && $0.hasCaseBattery })
        #expect(db.disclaimer.contains("MRSOLDZ.STUDIO"))
        #expect(db.disclaimer.contains("SoundGuys B&K 5128"))
    }

    @Test("All 15 community presets match exact roster and clip-free preamp math")
    func all15PresetsRosterAndPreamp() throws {
        let db = try AcousticProfileRepository().loadDatabase()
        let expectedByModel: [String: [String]] = [
            "headphone-1": [
                "SOUNDGUYS HOUSE",
                "DMS / LTT LABS",
                "HARMAN (1)",
                "SEROTONIN (1)",
                "V14 ULTIMATE",
            ],
            "headphone-1-pro": [
                "SOUNDGUYS 5128",
                "DUAL-DRIVER FIX",
                "METROPOLIS FLAT",
                "BASSYVERB V4",
                "WARM STUDIO",
            ],
            "ear-3": [
                "HARMAN (3)",
                "STUDIO DELTA",
                "MICRO (3)",
                "SUPERNOVA",
                "RIOT / ROCK (3)",
            ],
        ]

        let grid = BiquadCalculator.generateLogFrequencyGrid(count: 481)
        var totalPresets = 0

        for device in db.devices {
            let expectedNames = try #require(expectedByModel[device.id])
            #expect(device.presets.count == 5)
            #expect(device.stockFrequencyResponse.count >= 17)

            for i in 0..<5 {
                let preset = device.presets[i]
                totalPresets += 1

                #expect(preset.code == "0\(i + 1)")
                #expect(preset.name == expectedNames[i])
                #expect(!preset.acousticDescription.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #expect(preset.bands.count == 8)

                for band in preset.bands {
                    #expect((20.0...20000.0).contains(band.frequencyHz))
                    #expect((-12.0...12.0).contains(band.gainDb))
                    #expect((0.3...10.0).contains(band.q))
                }

                let computedPreamp = BiquadCalculator.computeRequiredPreampDb(bands: preset.bands)
                let peakBoost = BiquadCalculator.computePeakPositiveGainDb(bands: preset.bands)
                #expect(abs(computedPreamp - preset.preampDb) < 1e-9)
                #expect(preset.preampDb <= 0.0)
                #expect(peakBoost + preset.preampDb <= -0.15)

                for hz in grid {
                    let netDb = BiquadCalculator.evaluateCompositeEqDb(bands: preset.bands, frequencyHz: hz) + preset.preampDb
                    #expect(netDb <= -0.15)
                }
            }
        }

        #expect(totalPresets == 15)
    }

    @Test("Flagship presets correct measured stock flaws for each model")
    func flagshipPresetsCorrectStockFlaws() throws {
        let db = try AcousticProfileRepository().loadDatabase()

        let ear3 = try #require(db.device(for: .ear3))
        let harman3 = ear3.presets[0].bands
        #expect((-5.6 ... -4.2).contains(BiquadCalculator.evaluateCompositeEqDb(bands: harman3, frequencyHz: 40)))
        #expect((3.8 ... 5.6).contains(BiquadCalculator.evaluateCompositeEqDb(bands: harman3, frequencyHz: 500)))
        #expect((-3.8 ... -2.5).contains(BiquadCalculator.evaluateCompositeEqDb(bands: harman3, frequencyHz: 3150)))
        #expect((2.0 ... 3.5).contains(BiquadCalculator.evaluateCompositeEqDb(bands: harman3, frequencyHz: 10000)))

        let hp1 = try #require(db.device(for: .headphone1))
        let sgHouse = hp1.presets[0].bands
        #expect((-3.2 ... -1.8).contains(BiquadCalculator.evaluateCompositeEqDb(bands: sgHouse, frequencyHz: 20)))
        #expect((1.5 ... 2.8).contains(BiquadCalculator.evaluateCompositeEqDb(bands: sgHouse, frequencyHz: 315)))
        #expect((1.8 ... 3.2).contains(BiquadCalculator.evaluateCompositeEqDb(bands: sgHouse, frequencyHz: 4000)))
        #expect((3.5 ... 5.5).contains(BiquadCalculator.evaluateCompositeEqDb(bands: sgHouse, frequencyHz: 16000)))

        let hp1Pro = try #require(db.device(for: .headphone1Pro))
        let sg5128 = hp1Pro.presets[0].bands
        #expect((1.6 ... 3.0).contains(BiquadCalculator.evaluateCompositeEqDb(bands: sg5128, frequencyHz: 400)))
        #expect((2.0 ... 3.8).contains(BiquadCalculator.evaluateCompositeEqDb(bands: sg5128, frequencyHz: 4000)))
        #expect((-5.2 ... -3.8).contains(BiquadCalculator.evaluateCompositeEqDb(bands: sg5128, frequencyHz: 5000)))
        #expect((-4.8 ... -3.5).contains(BiquadCalculator.evaluateCompositeEqDb(bands: sg5128, frequencyHz: 8000)))
    }

    @Test("RBJ BiquadCalculator satisfies core filter invariants")
    func biquadInvariants() {
        let flat = PeqBand(filterType: .PK, frequencyHz: 1000, gainDb: 0.0, q: 1.0)
        #expect(abs(BiquadCalculator.evaluateBandMagnitudeDb(band: flat, frequencyHz: 1000)) < 1e-6)

        let pk = PeqBand(filterType: .PK, frequencyHz: 1000, gainDb: 6.0, q: 2.0)
        #expect(abs(BiquadCalculator.evaluateBandMagnitudeDb(band: pk, frequencyHz: 1000) - 6.0) < 0.01)
        #expect(abs(BiquadCalculator.evaluateBandMagnitudeDb(band: pk, frequencyHz: 20)) < 0.1)

        let ls = PeqBand(filterType: .LS, frequencyHz: 100, gainDb: -5.0, q: 0.71)
        #expect(abs(BiquadCalculator.evaluateBandMagnitudeDb(band: ls, frequencyHz: 20) - (-5.0)) < 0.1)
        #expect(abs(BiquadCalculator.evaluateBandMagnitudeDb(band: ls, frequencyHz: 10000)) < 0.1)

        let hs = PeqBand(filterType: .HS, frequencyHz: 8000, gainDb: 4.0, q: 0.71)
        #expect(abs(BiquadCalculator.evaluateBandMagnitudeDb(band: hs, frequencyHz: 100)) < 0.1)
        #expect(BiquadCalculator.evaluateBandMagnitudeDb(band: hs, frequencyHz: 18000) > 3.5)

        #expect(BiquadCalculator.computePeakPositiveGainDb(bands: [ls]) == 0.0)
        #expect(BiquadCalculator.computeRequiredPreampDb(bands: [ls]) == 0.0)
        #expect(
            BiquadCalculator.formatHeadroomGuardSummary(preampDb: -5.0, peakBoostDb: 4.79)
                == "PREAMP -5.0 dB · PEAK +4.8 dB · CLIP-FREE"
        )
    }
}
