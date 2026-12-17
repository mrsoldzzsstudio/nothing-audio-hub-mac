import Foundation

public struct FrequencyCurveSample: Equatable, Sendable {
    public let frequencyHz: Double
    public let stockDb: Double
    public let eqDeltaDb: Double
    public let correctedDb: Double

    public init(frequencyHz: Double, stockDb: Double, eqDeltaDb: Double, correctedDb: Double) {
        self.frequencyHz = frequencyHz
        self.stockDb = stockDb
        self.eqDeltaDb = eqDeltaDb
        self.correctedDb = correctedDb
    }
}

/// Normalized RBJ digital biquad filter coefficients:
/// H(z) = (b0 + b1*z^-1 + b2*z^-2) / (1 + a1*z^-1 + a2*z^-2)
public struct BiquadCoefficients: Equatable, Sendable {
    public let b0: Double
    public let b1: Double
    public let b2: Double
    public let a1: Double
    public let a2: Double
    public let isIdentity: Bool

    public static let identity = BiquadCoefficients(b0: 1.0, b1: 0.0, b2: 0.0, a1: 0.0, a2: 0.0, isIdentity: true)

    public init(b0: Double, b1: Double, b2: Double, a1: Double, a2: Double, isIdentity: Bool = false) {
        self.b0 = b0
        self.b1 = b1
        self.b2 = b2
        self.a1 = a1
        self.a2 = a2
        self.isIdentity = isIdentity
    }
}

/// Robert Bristow-Johnson (RBJ) Audio EQ Cookbook digital biquad transfer function engine.
/// Evaluates peaking (PK), low-shelf (LS), and high-shelf (HS) filters and computes
/// clip-free preamp headroom across 20 Hz - 20 kHz.
public enum BiquadCalculator {
    public static let defaultSampleRateHz: Double = 48000.0
    public static let minFrequencyHz: Double = 20.0
    public static let maxFrequencyHz: Double = 20000.0

    public static func generateLogFrequencyGrid(
        count: Int = 241,
        minHz: Double = minFrequencyHz,
        maxHz: Double = maxFrequencyHz
    ) -> [Double] {
        precondition(count >= 2, "Grid requires at least 2 frequency points.")
        var grid = [Double](repeating: 0.0, count: count)
        let ratio = maxHz / minHz
        for i in 0..<count {
            let t = Double(i) / Double(count - 1)
            grid[i] = minHz * pow(ratio, t)
        }
        return grid
    }

    public static func computeCoefficients(
        band: PeqBand,
        sampleRateHz: Double = defaultSampleRateHz
    ) -> BiquadCoefficients {
        guard sampleRateHz > 0, abs(band.gainDb) >= 1e-9 else {
            return .identity
        }

        let nyquistSafe = max(20.0, sampleRateHz * 0.49)
        let fc = min(max(band.frequencyHz, 10.0), nyquistSafe)
        let q = min(max(band.q, 0.1), 20.0)
        let aAmp = pow(10.0, band.gainDb / 40.0)
        let w0 = 2.0 * Double.pi * fc / sampleRateHz
        let cosW0 = cos(w0)
        let sinW0 = sin(w0)
        let alpha = sinW0 / (2.0 * q)

        let b0: Double
        let b1: Double
        let b2: Double
        let a0: Double
        let a1: Double
        let a2: Double

        switch band.filterType {
        case .PK:
            b0 = 1.0 + alpha * aAmp
            b1 = -2.0 * cosW0
            b2 = 1.0 - alpha * aAmp
            a0 = 1.0 + alpha / aAmp
            a1 = -2.0 * cosW0
            a2 = 1.0 - alpha / aAmp

        case .LS:
            let sqA = sqrt(aAmp)
            let twoSqAAlpha = 2.0 * sqA * alpha
            b0 = aAmp * ((aAmp + 1.0) - (aAmp - 1.0) * cosW0 + twoSqAAlpha)
            b1 = 2.0 * aAmp * ((aAmp - 1.0) - (aAmp + 1.0) * cosW0)
            b2 = aAmp * ((aAmp + 1.0) - (aAmp - 1.0) * cosW0 - twoSqAAlpha)
            a0 = (aAmp + 1.0) + (aAmp - 1.0) * cosW0 + twoSqAAlpha
            a1 = -2.0 * ((aAmp - 1.0) + (aAmp + 1.0) * cosW0)
            a2 = (aAmp + 1.0) + (aAmp - 1.0) * cosW0 - twoSqAAlpha

        case .HS:
            let sqA = sqrt(aAmp)
            let twoSqAAlpha = 2.0 * sqA * alpha
            b0 = aAmp * ((aAmp + 1.0) + (aAmp - 1.0) * cosW0 + twoSqAAlpha)
            b1 = -2.0 * aAmp * ((aAmp - 1.0) + (aAmp + 1.0) * cosW0)
            b2 = aAmp * ((aAmp + 1.0) + (aAmp - 1.0) * cosW0 - twoSqAAlpha)
            a0 = (aAmp + 1.0) - (aAmp - 1.0) * cosW0 + twoSqAAlpha
            a1 = 2.0 * ((aAmp - 1.0) - (aAmp + 1.0) * cosW0)
            a2 = (aAmp + 1.0) - (aAmp - 1.0) * cosW0 - twoSqAAlpha
        }

        return BiquadCoefficients(
            b0: b0 / a0,
            b1: b1 / a0,
            b2: b2 / a0,
            a1: a1 / a0,
            a2: a2 / a0,
            isIdentity: false
        )
    }

    public static func evaluateBandMagnitudeDb(
        band: PeqBand,
        frequencyHz: Double,
        sampleRateHz: Double = defaultSampleRateHz
    ) -> Double {
        let c = computeCoefficients(band: band, sampleRateHz: sampleRateHz)
        if c.isIdentity { return 0.0 }

        let w = 2.0 * Double.pi * frequencyHz / sampleRateHz
        let cosW = cos(w)
        let sinW = sin(w)
        let cos2W = cos(2.0 * w)
        let sin2W = sin(2.0 * w)

        let numRe = c.b0 + c.b1 * cosW + c.b2 * cos2W
        let numIm = -c.b1 * sinW - c.b2 * sin2W
        let denRe = 1.0 + c.a1 * cosW + c.a2 * cos2W
        let denIm = -c.a1 * sinW - c.a2 * sin2W

        let magSquared = (numRe * numRe + numIm * numIm) / max(denRe * denRe + denIm * denIm, 1e-20)
        return 10.0 * log10(max(magSquared, 1e-20))
    }

    public static func evaluateCompositeEqDb(
        bands: [PeqBand],
        frequencyHz: Double,
        sampleRateHz: Double = defaultSampleRateHz
    ) -> Double {
        var sum = 0.0
        for band in bands {
            sum += evaluateBandMagnitudeDb(band: band, frequencyHz: frequencyHz, sampleRateHz: sampleRateHz)
        }
        return sum
    }

    public static func computePeakPositiveGainDb(
        bands: [PeqBand],
        sampleRateHz: Double = defaultSampleRateHz
    ) -> Double {
        guard !bands.isEmpty else { return 0.0 }
        let grid = generateLogFrequencyGrid(count: 481, minHz: minFrequencyHz, maxHz: maxFrequencyHz)
        var maxPositiveGain = 0.0
        for hz in grid {
            let gain = evaluateCompositeEqDb(bands: bands, frequencyHz: hz, sampleRateHz: sampleRateHz)
            if gain > maxPositiveGain {
                maxPositiveGain = gain
            }
        }
        return maxPositiveGain <= 0.02 ? 0.0 : maxPositiveGain
    }

    public static func computeRequiredPreampDb(
        bands: [PeqBand],
        safetyMarginDb: Double = 0.2,
        sampleRateHz: Double = defaultSampleRateHz
    ) -> Double {
        let maxPositiveGain = computePeakPositiveGainDb(bands: bands, sampleRateHz: sampleRateHz)
        if maxPositiveGain <= 0.02 {
            return 0.0
        }
        let attenuation = ceil((maxPositiveGain + safetyMarginDb) * 10.0) / 10.0
        return -attenuation
    }

    public static func formatHeadroomGuardSummary(preampDb: Double, peakBoostDb: Double) -> String {
        let clampedPeak = max(0.0, peakBoostDb)
        return String(format: "PREAMP %.1f dB · PEAK +%.1f dB · CLIP-FREE", locale: Locale(identifier: "en_US_POSIX"), preampDb, clampedPeak)
    }

    public static func interpolateStockDb(stockPoints: [AcousticPoint], frequencyHz: Double) -> Double {
        guard !stockPoints.isEmpty else { return 0.0 }
        if frequencyHz <= stockPoints[0].hz { return stockPoints[0].db }
        if frequencyHz >= stockPoints[stockPoints.count - 1].hz { return stockPoints[stockPoints.count - 1].db }

        let logTarget = log10(frequencyHz)
        for i in 0..<(stockPoints.count - 1) {
            let p0 = stockPoints[i]
            let p1 = stockPoints[i + 1]
            if frequencyHz >= p0.hz && frequencyHz <= p1.hz {
                let log0 = log10(p0.hz)
                let log1 = log10(p1.hz)
                let t = (logTarget - log0) / max(log1 - log0, 1e-12)
                return p0.db + t * (p1.db - p0.db)
            }
        }
        return stockPoints[stockPoints.count - 1].db
    }

    public static func computeCurves(
        stockPoints: [AcousticPoint],
        bands: [PeqBand],
        gridPoints: Int = 200,
        sampleRateHz: Double = defaultSampleRateHz
    ) -> [FrequencyCurveSample] {
        let freqs = generateLogFrequencyGrid(count: gridPoints, minHz: minFrequencyHz, maxHz: maxFrequencyHz)
        return freqs.map { hz in
            let stockDb = interpolateStockDb(stockPoints: stockPoints, frequencyHz: hz)
            let eqDeltaDb = evaluateCompositeEqDb(bands: bands, frequencyHz: hz, sampleRateHz: sampleRateHz)
            return FrequencyCurveSample(frequencyHz: hz, stockDb: stockDb, eqDeltaDb: eqDeltaDb, correctedDb: stockDb + eqDeltaDb)
        }
    }
}
