import Foundation
import Testing
@testable import NothingAudioHubCore

@Suite("Real-Time PEQ DSP")
struct RealtimeDspTests {

    @Test("Real-time 8-band PEQ matches analytical magnitude at 44.1 kHz and 48 kHz")
    func realtimePeqMatchesAnalyticalResponse() throws {
        let db = try AcousticProfileRepository().loadDatabase()
        let hp1 = try #require(db.device(for: .headphone1))
        let soundGuysPreset = hp1.presets[0]

        for sampleRate in [44100.0, 48000.0] {
            let processor = RealtimePeqProcessor(sampleRateHz: sampleRate)
            let preamp = BiquadCalculator.computeRequiredPreampDb(bands: soundGuysPreset.bands, sampleRateHz: sampleRate)

            for testFreq in [40.0, 315.0, 4000.0, 12000.0] {
                processor.configure(
                    bands: soundGuysPreset.bands,
                    preampDb: preamp,
                    sampleRateHz: sampleRate,
                    enabled: true,
                    resetFilterStates: true
                )

                let frameCount = Int(sampleRate * 0.5)
                let amp: Float = 0.25
                var inL = [Float](repeating: 0, count: frameCount)
                var inR = [Float](repeating: 0, count: frameCount)
                for i in 0..<frameCount {
                    let s = amp * Float(sin(2.0 * Double.pi * testFreq * Double(i) / sampleRate))
                    inL[i] = s
                    inR[i] = s
                }

                let (outL, outR) = processor.processStereoArrays(left: inL, right: inR)
                let start = frameCount / 2
                let inRms = rms(inL[start..<frameCount])
                let outRmsL = rms(outL[start..<frameCount])
                let outRmsR = rms(outR[start..<frameCount])

                let measuredDbL = 20.0 * log10(outRmsL / inRms)
                let measuredDbR = 20.0 * log10(outRmsR / inRms)
                let expectedDb = BiquadCalculator.evaluateCompositeEqDb(
                    bands: soundGuysPreset.bands,
                    frequencyHz: testFreq,
                    sampleRateHz: sampleRate
                ) + preamp

                #expect(abs(measuredDbL - expectedDb) < 0.15)
                #expect(abs(measuredDbR - expectedDb) < 0.15)
            }
        }
    }

    @Test("Safety limiter prevents clipping on overdriven input and rejects NaN/Inf")
    func safetyLimiterAndNonFiniteGuard() {
        let processor = RealtimePeqProcessor(sampleRateHz: 48000.0)
        let heavyBoost = [PeqBand(filterType: .PK, frequencyHz: 1000, gainDb: 12.0, q: 1.0)]
        processor.configure(bands: heavyBoost, preampDb: 0.0, sampleRateHz: 48000.0, enabled: true, resetFilterStates: true)

        let n = 4800
        var inL = [Float](repeating: 0, count: n)
        var inR = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let s = 0.9 * Float(sin(2.0 * Double.pi * 1000.0 * Double(i) / 48000.0))
            inL[i] = s
            inR[i] = s
        }
        inL[100] = .nan
        inR[200] = .infinity

        let (outL, outR) = processor.processStereoArrays(left: inL, right: inR)
        for i in 0..<n {
            #expect(outL[i].isFinite)
            #expect(outR[i].isFinite)
            #expect(abs(outL[i]) <= 0.996)
            #expect(abs(outR[i]) <= 0.996)
        }

        let telemetry = processor.snapshotTelemetry()
        #expect(telemetry.limiterEngagedFrames > 0)
        #expect(telemetry.maxLimiterReductionDb < 0.0)
    }

    @Test("Interleaved stereo processing matches planar processing")
    func interleavedMatchesPlanar() {
        let bands = [
            PeqBand(filterType: .LS, frequencyHz: 60, gainDb: 3.0, q: 0.71),
            PeqBand(filterType: .PK, frequencyHz: 4000, gainDb: 2.8, q: 3.2),
            PeqBand(filterType: .HS, frequencyHz: 10500, gainDb: 4.0, q: 0.71),
        ]
        let pPlanar = RealtimePeqProcessor(sampleRateHz: 44100)
        let pInterleaved = RealtimePeqProcessor(sampleRateHz: 44100)
        pPlanar.configure(bands: bands, sampleRateHz: 44100, enabled: true, resetFilterStates: true)
        pInterleaved.configure(bands: bands, sampleRateHz: 44100, enabled: true, resetFilterStates: true)

        let frames = 1024
        var inL = [Float](repeating: 0, count: frames)
        var inR = [Float](repeating: 0, count: frames)
        var interleavedIn = [Float](repeating: 0, count: frames * 2)
        var interleavedOut = [Float](repeating: 0, count: frames * 2)

        for i in 0..<frames {
            let l = 0.3 * Float(sin(2.0 * Double.pi * 440.0 * Double(i) / 44100.0))
            let r = 0.25 * Float(sin(2.0 * Double.pi * 1200.0 * Double(i) / 44100.0))
            inL[i] = l
            inR[i] = r
            interleavedIn[i * 2] = l
            interleavedIn[i * 2 + 1] = r
        }

        let (planarL, planarR) = pPlanar.processStereoArrays(left: inL, right: inR)
        interleavedIn.withUnsafeBufferPointer { inPtr in
            interleavedOut.withUnsafeMutableBufferPointer { outPtr in
                pInterleaved.processInterleavedStereo(
                    input: inPtr.baseAddress!,
                    output: outPtr.baseAddress!,
                    frameCount: frames
                )
            }
        }

        for i in 0..<frames {
            #expect(abs(planarL[i] - interleavedOut[i * 2]) < 1e-6)
            #expect(abs(planarR[i] - interleavedOut[i * 2 + 1]) < 1e-6)
        }
    }

    private func rms(_ slice: ArraySlice<Float>) -> Double {
        var sumSq = 0.0
        for s in slice {
            sumSq += Double(s) * Double(s)
        }
        return sqrt(sumSq / Double(slice.count))
    }
}
