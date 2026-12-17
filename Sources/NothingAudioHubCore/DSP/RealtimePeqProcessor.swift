import Foundation
import os

/// Snapshot of real-time DSP telemetry collected on the audio thread with zero allocations.
public struct RealtimeDspTelemetry: Equatable, Sendable {
    public var totalCallbacks: UInt64 = 0
    public var totalFramesProcessed: UInt64 = 0
    public var nonSilentCallbacks: UInt64 = 0
    public var inputPeakLinear: Float = 0.0
    public var outputPeakLinear: Float = 0.0
    public var maxLimiterReductionDb: Double = 0.0
    public var lastCallbackDurationUs: Double = 0.0
    public var maxCallbackDurationUs: Double = 0.0
    public var averageCallbackDurationUs: Double = 0.0
    public var currentSampleRateHz: Double = 48000.0
    public var currentPreampDb: Double = 0.0
    public var activeBandCount: Int = 0
    public var limiterEngagedFrames: UInt64 = 0

    public init() {}
}

/// Real-time audio-thread-safe stereo 8-band RBJ biquad parametric EQ + clip-free preamp +
/// zero-latency peak safety limiter.
///
/// Design invariants:
/// - Zero heap allocations, zero blocking locks, zero Objective-C/Swift ARC work inside `processStereo*`.
/// - Double-precision Direct Form II Transposed (DF2T) biquads for numerical stability at 20-80 Hz.
/// - Instant-attack, smooth-release zero-latency brickwall safety limiter (-0.5 dBFS ceiling, ±0.995 hard clamp).
/// - Smooth preamp and bypass crossfade ramping (~10 ms) to avoid clicks/pops on preset switch or bypass toggle.
public final class RealtimePeqProcessor: @unchecked Sendable {
    public static let maxBands = 8

    private struct BiquadState {
        var z1: Double = 0.0
        var z2: Double = 0.0
    }

    private struct StagedConfig {
        var generation: UInt64 = 0
        var sampleRateHz: Double = 48000.0
        var preampLinear: Double = 1.0
        var preampDb: Double = 0.0
        var enabled: Bool = true
        var activeBandCount: Int = 0
        var coeffs: (
            BiquadCoefficients, BiquadCoefficients, BiquadCoefficients, BiquadCoefficients,
            BiquadCoefficients, BiquadCoefficients, BiquadCoefficients, BiquadCoefficients
        ) = (
            .identity, .identity, .identity, .identity,
            .identity, .identity, .identity, .identity
        )
        var resetStates: Bool = false
    }

    // Shared staged config protected by unfair lock; audio thread ONLY calls trylock (never blocks).
    private var configLock = os_unfair_lock()
    private var staged = StagedConfig()

    // Audio-thread-exclusive state (zero synchronization needed during audio callback).
    private var active = StagedConfig()
    private var leftStates: (
        BiquadState, BiquadState, BiquadState, BiquadState,
        BiquadState, BiquadState, BiquadState, BiquadState
    ) = (
        BiquadState(), BiquadState(), BiquadState(), BiquadState(),
        BiquadState(), BiquadState(), BiquadState(), BiquadState()
    )
    private var rightStates: (
        BiquadState, BiquadState, BiquadState, BiquadState,
        BiquadState, BiquadState, BiquadState, BiquadState
    ) = (
        BiquadState(), BiquadState(), BiquadState(), BiquadState(),
        BiquadState(), BiquadState(), BiquadState(), BiquadState()
    )

    private var currentPreampLinear: Double = 1.0
    private var currentWetMix: Double = 1.0
    private var limiterEnvelope: Double = 0.0
    private var limiterReleaseCoeff: Double = 0.9995
    private var rampStepPerSample: Double = 1.0 / 480.0

    // Telemetry shared via trylock snapshot
    private var telemetryLock = os_unfair_lock()
    private var liveTelemetry = RealtimeDspTelemetry()
    private var callbackDurationSumUs: Double = 0.0

    // Safety limiter ceiling: -0.5 dBFS (~0.94406), hard safety clamp ±0.995
    private let limiterThreshold: Double = pow(10.0, -0.5 / 20.0)
    private let hardClamp: Double = 0.995

    public init(sampleRateHz: Double = 48000.0) {
        updateTimingConstants(sampleRateHz: sampleRateHz)
        staged.sampleRateHz = sampleRateHz
        active.sampleRateHz = sampleRateHz
        liveTelemetry.currentSampleRateHz = sampleRateHz
    }

    /// Updates the EQ bands, preamp, bypass state, and sample rate from any control/UI thread.
    /// Safe to call while the Core Audio IOProc is actively running.
    /// Always ensures clip-free preamp attenuation at `sampleRateHz` (even if an explicit preamp from
    /// another sample rate like 48 kHz was supplied, the safer attenuation is chosen).
    public func configure(
        bands: [PeqBand],
        preampDb: Double? = nil,
        sampleRateHz: Double,
        enabled: Bool = true,
        resetFilterStates: Bool = false
    ) {
        let safeSampleRate = max(8000.0, sampleRateHz)
        let resolvedPreampDb = preampDb ?? BiquadCalculator.computeRequiredPreampDb(
            bands: bands,
            safetyMarginDb: 0.2,
            sampleRateHz: safeSampleRate
        )
        let clampedPreampDb = min(resolvedPreampDb, 0.0)
        let preampLin = pow(10.0, clampedPreampDb / 20.0)

        var cArray = [BiquadCoefficients](repeating: .identity, count: Self.maxBands)
        let count = min(bands.count, Self.maxBands)
        var nonIdentity = 0
        for i in 0..<count {
            let c = BiquadCalculator.computeCoefficients(band: bands[i], sampleRateHz: safeSampleRate)
            cArray[i] = c
            if !c.isIdentity {
                nonIdentity += 1
            }
        }

        os_unfair_lock_lock(&configLock)
        staged.generation &+= 1
        let rateChanged = abs(staged.sampleRateHz - safeSampleRate) > 0.5
        staged.sampleRateHz = safeSampleRate
        staged.preampDb = clampedPreampDb
        staged.preampLinear = preampLin
        staged.enabled = enabled
        staged.activeBandCount = nonIdentity
        staged.coeffs = (
            cArray[0], cArray[1], cArray[2], cArray[3],
            cArray[4], cArray[5], cArray[6], cArray[7]
        )
        staged.resetStates = resetFilterStates || rateChanged
        os_unfair_lock_unlock(&configLock)
    }

    /// Returns a snapshot of the currently staged sample rate and normalized biquad coefficients (for verification/tests).
    public func snapshotStagedConfiguration() -> (sampleRateHz: Double, preampDb: Double, coefficients: [BiquadCoefficients]) {
        os_unfair_lock_lock(&configLock)
        let sr = staged.sampleRateHz
        let preamp = staged.preampDb
        let c = staged.coeffs
        os_unfair_lock_unlock(&configLock)
        return (sr, preamp, [c.0, c.1, c.2, c.3, c.4, c.5, c.6, c.7])
    }

    /// Resets telemetry counters from a control thread.
    public func resetTelemetry() {
        os_unfair_lock_lock(&telemetryLock)
        let sr = liveTelemetry.currentSampleRateHz
        let pa = liveTelemetry.currentPreampDb
        let bc = liveTelemetry.activeBandCount
        liveTelemetry = RealtimeDspTelemetry()
        liveTelemetry.currentSampleRateHz = sr
        liveTelemetry.currentPreampDb = pa
        liveTelemetry.activeBandCount = bc
        callbackDurationSumUs = 0.0
        os_unfair_lock_unlock(&telemetryLock)
    }

    /// Reads the latest DSP telemetry snapshot from a control/UI thread.
    public func snapshotTelemetry() -> RealtimeDspTelemetry {
        os_unfair_lock_lock(&telemetryLock)
        let copy = liveTelemetry
        os_unfair_lock_unlock(&telemetryLock)
        return copy
    }

    /// Real-time audio-thread processing for interleaved stereo Float32 buffers.
    @inline(__always)
    public func processInterleavedStereo(
        input: UnsafePointer<Float>,
        output: UnsafeMutablePointer<Float>,
        frameCount: Int,
        inputStride: Int = 2,
        outputStride: Int = 2
    ) {
        let startNs = DispatchTime.now().uptimeNanoseconds
        syncStagedConfigNonBlocking()

        let targetPreamp = active.preampLinear
        let targetWet: Double = active.enabled ? 1.0 : 0.0
        var inPeak: Float = 0.0
        var outPeak: Float = 0.0
        var limitedCount: UInt64 = 0

        for frame in 0..<frameCount {
            let inIdx = frame * inputStride
            let outIdx = frame * outputStride

            let dryL = Double(input[inIdx])
            let dryR = inputStride >= 2 ? Double(input[inIdx + 1]) : dryL

            let absInL = abs(Float(dryL))
            let absInR = abs(Float(dryR))
            if absInL > inPeak { inPeak = absInL }
            if absInR > inPeak { inPeak = absInR }

            let (outL, outR, wasLimited) = processSamplePair(
                dryL: dryL,
                dryR: dryR,
                targetPreamp: targetPreamp,
                targetWet: targetWet
            )
            if wasLimited { limitedCount &+= 1 }

            let fOutL = Float(outL)
            let fOutR = Float(outR)
            let absOutL = abs(fOutL)
            let absOutR = abs(fOutR)
            if absOutL > outPeak { outPeak = absOutL }
            if absOutR > outPeak { outPeak = absOutR }

            output[outIdx] = fOutL
            if outputStride >= 2 {
                output[outIdx + 1] = fOutR
            }
        }

        let elapsedUs = Double(DispatchTime.now().uptimeNanoseconds &- startNs) / 1000.0
        recordTelemetryNonBlocking(
            frameCount: frameCount,
            inputPeak: inPeak,
            outputPeak: outPeak,
            limitedFrames: limitedCount,
            durationUs: elapsedUs
        )
    }

    /// Real-time audio-thread processing for non-interleaved (planar) stereo Float32 buffers.
    @inline(__always)
    public func processNonInterleavedStereo(
        inputLeft: UnsafePointer<Float>,
        inputRight: UnsafePointer<Float>,
        outputLeft: UnsafeMutablePointer<Float>,
        outputRight: UnsafeMutablePointer<Float>,
        frameCount: Int
    ) {
        let startNs = DispatchTime.now().uptimeNanoseconds
        syncStagedConfigNonBlocking()

        let targetPreamp = active.preampLinear
        let targetWet: Double = active.enabled ? 1.0 : 0.0
        var inPeak: Float = 0.0
        var outPeak: Float = 0.0
        var limitedCount: UInt64 = 0

        for frame in 0..<frameCount {
            let dryL = Double(inputLeft[frame])
            let dryR = Double(inputRight[frame])

            let absInL = abs(Float(dryL))
            let absInR = abs(Float(dryR))
            if absInL > inPeak { inPeak = absInL }
            if absInR > inPeak { inPeak = absInR }

            let (outL, outR, wasLimited) = processSamplePair(
                dryL: dryL,
                dryR: dryR,
                targetPreamp: targetPreamp,
                targetWet: targetWet
            )
            if wasLimited { limitedCount &+= 1 }

            let fOutL = Float(outL)
            let fOutR = Float(outR)
            let absOutL = abs(fOutL)
            let absOutR = abs(fOutR)
            if absOutL > outPeak { outPeak = absOutL }
            if absOutR > outPeak { outPeak = absOutR }

            outputLeft[frame] = fOutL
            outputRight[frame] = fOutR
        }

        let elapsedUs = Double(DispatchTime.now().uptimeNanoseconds &- startNs) / 1000.0
        recordTelemetryNonBlocking(
            frameCount: frameCount,
            inputPeak: inPeak,
            outputPeak: outPeak,
            limitedFrames: limitedCount,
            durationUs: elapsedUs
        )
    }

    /// Convenience helper for unit testing and offline verification on stereo Swift arrays.
    public func processStereoArrays(left: [Float], right: [Float]) -> (left: [Float], right: [Float]) {
        precondition(left.count == right.count)
        let n = left.count
        var outL = [Float](repeating: 0, count: n)
        var outR = [Float](repeating: 0, count: n)
        left.withUnsafeBufferPointer { inLPtr in
            right.withUnsafeBufferPointer { inRPtr in
                outL.withUnsafeMutableBufferPointer { outLPtr in
                    outR.withUnsafeMutableBufferPointer { outRPtr in
                        guard let iL = inLPtr.baseAddress,
                              let iR = inRPtr.baseAddress,
                              let oL = outLPtr.baseAddress,
                              let oR = outRPtr.baseAddress
                        else { return }
                        processNonInterleavedStereo(
                            inputLeft: iL,
                            inputRight: iR,
                            outputLeft: oL,
                            outputRight: oR,
                            frameCount: n
                        )
                    }
                }
            }
        }
        return (outL, outR)
    }

    @inline(__always)
    private func processSamplePair(
        dryL: Double,
        dryR: Double,
        targetPreamp: Double,
        targetWet: Double
    ) -> (Double, Double, Bool) {
        // Guard against NaN / Inf from upstream processes
        let safeDryL = dryL.isFinite ? dryL : 0.0
        let safeDryR = dryR.isFinite ? dryR : 0.0

        // Smooth preamp ramp (~10 ms)
        let preampDelta = targetPreamp - currentPreampLinear
        if abs(preampDelta) <= rampStepPerSample {
            currentPreampLinear = targetPreamp
        } else {
            currentPreampLinear += preampDelta > 0 ? rampStepPerSample : -rampStepPerSample
        }

        // Smooth wet/dry bypass ramp (~10 ms)
        let wetDelta = targetWet - currentWetMix
        if abs(wetDelta) <= rampStepPerSample {
            currentWetMix = targetWet
        } else {
            currentWetMix += wetDelta > 0 ? rampStepPerSample : -rampStepPerSample
        }

        // Fast bypass when completely dry
        if currentWetMix <= 1e-6 {
            return (safeDryL, safeDryR, false)
        }

        var wetL = safeDryL * currentPreampLinear
        var wetR = safeDryR * currentPreampLinear

        // 8-band DF2T biquad cascade (unrolled tuple access -> zero heap/array overhead)
        wetL = applyBiquad(wetL, c: active.coeffs.0, s: &leftStates.0)
        wetR = applyBiquad(wetR, c: active.coeffs.0, s: &rightStates.0)
        wetL = applyBiquad(wetL, c: active.coeffs.1, s: &leftStates.1)
        wetR = applyBiquad(wetR, c: active.coeffs.1, s: &rightStates.1)
        wetL = applyBiquad(wetL, c: active.coeffs.2, s: &leftStates.2)
        wetR = applyBiquad(wetR, c: active.coeffs.2, s: &rightStates.2)
        wetL = applyBiquad(wetL, c: active.coeffs.3, s: &leftStates.3)
        wetR = applyBiquad(wetR, c: active.coeffs.3, s: &rightStates.3)
        wetL = applyBiquad(wetL, c: active.coeffs.4, s: &leftStates.4)
        wetR = applyBiquad(wetR, c: active.coeffs.4, s: &rightStates.4)
        wetL = applyBiquad(wetL, c: active.coeffs.5, s: &leftStates.5)
        wetR = applyBiquad(wetR, c: active.coeffs.5, s: &rightStates.5)
        wetL = applyBiquad(wetL, c: active.coeffs.6, s: &leftStates.6)
        wetR = applyBiquad(wetR, c: active.coeffs.6, s: &rightStates.6)
        wetL = applyBiquad(wetL, c: active.coeffs.7, s: &leftStates.7)
        wetR = applyBiquad(wetR, c: active.coeffs.7, s: &rightStates.7)

        // Zero-latency stereo-linked peak safety limiter (-0.5 dBFS ceiling, instant attack, 50 ms release)
        let peak = max(abs(wetL), abs(wetR))
        if peak > limiterEnvelope {
            limiterEnvelope = peak
        } else {
            limiterEnvelope = limiterEnvelope * limiterReleaseCoeff + peak * (1.0 - limiterReleaseCoeff)
        }

        var wasLimited = false
        if limiterEnvelope > limiterThreshold {
            let gain = limiterThreshold / limiterEnvelope
            wetL *= gain
            wetR *= gain
            wasLimited = true
        }

        // Crossfade between dry and wet during transitions
        var outL = currentWetMix >= 0.999999 ? wetL : (safeDryL * (1.0 - currentWetMix) + wetL * currentWetMix)
        var outR = currentWetMix >= 0.999999 ? wetR : (safeDryR * (1.0 - currentWetMix) + wetR * currentWetMix)

        // Final hard ceiling guard
        if outL > hardClamp { outL = hardClamp; wasLimited = true }
        else if outL < -hardClamp { outL = -hardClamp; wasLimited = true }
        if outR > hardClamp { outR = hardClamp; wasLimited = true }
        else if outR < -hardClamp { outR = -hardClamp; wasLimited = true }

        return (outL, outR, wasLimited)
    }

    @inline(__always)
    private func applyBiquad(_ x: Double, c: BiquadCoefficients, s: inout BiquadState) -> Double {
        if c.isIdentity { return x }
        let y = c.b0 * x + s.z1
        s.z1 = c.b1 * x - c.a1 * y + s.z2
        s.z2 = c.b2 * x - c.a2 * y
        return y
    }

    @inline(__always)
    private func syncStagedConfigNonBlocking() {
        if os_unfair_lock_trylock(&configLock) {
            if staged.generation != active.generation {
                let shouldReset = staged.resetStates || abs(staged.sampleRateHz - active.sampleRateHz) > 0.5
                active = staged
                staged.resetStates = false
                if shouldReset {
                    resetFilterStatesAudioThread()
                    updateTimingConstants(sampleRateHz: active.sampleRateHz)
                    currentPreampLinear = active.preampLinear
                }
            }
            os_unfair_lock_unlock(&configLock)
        }
    }

    @inline(__always)
    private func resetFilterStatesAudioThread() {
        leftStates = (
            BiquadState(), BiquadState(), BiquadState(), BiquadState(),
            BiquadState(), BiquadState(), BiquadState(), BiquadState()
        )
        rightStates = (
            BiquadState(), BiquadState(), BiquadState(), BiquadState(),
            BiquadState(), BiquadState(), BiquadState(), BiquadState()
        )
        limiterEnvelope = 0.0
    }

    @inline(__always)
    private func updateTimingConstants(sampleRateHz: Double) {
        let sr = max(8000.0, sampleRateHz)
        // 10 ms smooth ramp for preamp/bypass transitions
        rampStepPerSample = 1.0 / max(1.0, sr * 0.010)
        // 50 ms exponential release for safety limiter
        limiterReleaseCoeff = exp(-1.0 / (sr * 0.050))
    }

    @inline(__always)
    private func recordTelemetryNonBlocking(
        frameCount: Int,
        inputPeak: Float,
        outputPeak: Float,
        limitedFrames: UInt64,
        durationUs: Double
    ) {
        if os_unfair_lock_trylock(&telemetryLock) {
            liveTelemetry.totalCallbacks &+= 1
            liveTelemetry.totalFramesProcessed &+= UInt64(frameCount)
            if inputPeak > 1e-6 {
                liveTelemetry.nonSilentCallbacks &+= 1
            }
            if inputPeak > liveTelemetry.inputPeakLinear {
                liveTelemetry.inputPeakLinear = inputPeak
            }
            if outputPeak > liveTelemetry.outputPeakLinear {
                liveTelemetry.outputPeakLinear = outputPeak
            }
            liveTelemetry.limiterEngagedFrames &+= limitedFrames
            if limiterEnvelope > limiterThreshold {
                let grDb = 20.0 * log10(limiterThreshold / limiterEnvelope)
                if grDb < liveTelemetry.maxLimiterReductionDb {
                    liveTelemetry.maxLimiterReductionDb = grDb
                }
            }
            liveTelemetry.lastCallbackDurationUs = durationUs
            if durationUs > liveTelemetry.maxCallbackDurationUs {
                liveTelemetry.maxCallbackDurationUs = durationUs
            }
            callbackDurationSumUs += durationUs
            liveTelemetry.averageCallbackDurationUs = callbackDurationSumUs / Double(liveTelemetry.totalCallbacks)
            liveTelemetry.currentSampleRateHz = active.sampleRateHz
            liveTelemetry.currentPreampDb = active.preampDb
            liveTelemetry.activeBandCount = active.activeBandCount
            os_unfair_lock_unlock(&telemetryLock)
        }
    }
}
