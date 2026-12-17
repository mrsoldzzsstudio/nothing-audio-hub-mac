import AppKit
import AudioToolbox
import CLockFreeRingBuffer
import CoreAudio
import Foundation
import NothingAudioHubCore
import os

public struct TapEngineSessionInfo: Equatable, Sendable {
    public let targetDeviceName: String
    public let targetDeviceTransport: String
    public let matchedNothingModel: DeviceModelId?
    public let tapMode: String
    public let sampleRateHz: Double
    public let tapFormatSampleRateHz: Double
    public let tapFormatChannels: UInt32
    public let tapBufferFrameSize: UInt32
    public let outputBufferFrameSize: UInt32
    public let targetOutputLatency: CoreAudioLatencyMetrics
    public let tapAggregateInputLatency: CoreAudioLatencyMetrics
    public let ownProcessExcluded: Bool

    public init(
        targetDeviceName: String,
        targetDeviceTransport: String,
        matchedNothingModel: DeviceModelId?,
        tapMode: String,
        sampleRateHz: Double,
        tapFormatSampleRateHz: Double,
        tapFormatChannels: UInt32,
        tapBufferFrameSize: UInt32,
        outputBufferFrameSize: UInt32,
        targetOutputLatency: CoreAudioLatencyMetrics,
        tapAggregateInputLatency: CoreAudioLatencyMetrics,
        ownProcessExcluded: Bool
    ) {
        self.targetDeviceName = targetDeviceName
        self.targetDeviceTransport = targetDeviceTransport
        self.matchedNothingModel = matchedNothingModel
        self.tapMode = tapMode
        self.sampleRateHz = sampleRateHz
        self.tapFormatSampleRateHz = tapFormatSampleRateHz
        self.tapFormatChannels = tapFormatChannels
        self.tapBufferFrameSize = tapBufferFrameSize
        self.outputBufferFrameSize = outputBufferFrameSize
        self.targetOutputLatency = targetOutputLatency
        self.tapAggregateInputLatency = tapAggregateInputLatency
        self.ownProcessExcluded = ownProcessExcluded
    }

    public var bufferCycleMs: Double {
        guard sampleRateHz > 0 else { return 0 }
        return Double(outputBufferFrameSize) * 1000.0 / sampleRateHz
    }
}

public struct TapTimingTelemetry: Equatable, Sendable {
    public var tapCallbacks: UInt64 = 0
    public var outputCallbacks: UInt64 = 0
    public var tapFramesTotal: UInt64 = 0
    public var outputFramesTotal: UInt64 = 0
    public var lastTapBufferFrames: UInt32 = 0
    public var lastOutputBufferFrames: UInt32 = 0
    public var ringUnderruns: UInt64 = 0
    public var ringOverruns: UInt64 = 0
    public var ringLatencyTrims: UInt64 = 0
    public var currentRingFillFrames: UInt32 = 0
    public var maxRingFillFrames: UInt32 = 0
    public var detectedTapInHostNs: UInt64 = 0
    public var detectedTapNowHostNs: UInt64 = 0
    public var detectedOutputNowHostNs: UInt64 = 0
    public var detectedOutputHostNs: UInt64 = 0
    public var detectedTapFrameOffset: Int = -1
    public var detectedOutputFrameOffset: Int = -1
    public var detectedTapPeak: Float = 0.0
    public var detectedOutputPeak: Float = 0.0

    public init() {}
}

public enum TapEngineState: Equatable, Sendable {
    case stopped(reason: String)
    case starting
    case running(TapEngineSessionInfo)
    case permissionDenied(detail: String)
    case error(OSStatus, String)

    public var isRunning: Bool {
        if case .running = self { return true }
        return false
    }
}

/// Real-time audio pipeline context shared via raw pointer with BOTH C IOProc callbacks
/// (Tap Capture IOProc -> Lock-Free SPSC Ring Buffer -> Direct Output IOProc).
/// Strictly zero heap allocations, zero blocking locks, zero ARC work on audio threads.
private final class DualTapIOContext {
    let processor: RealtimePeqProcessor
    let ring: OpaquePointer // NahStereoRingBuffer *
    let scratchInterleaved: UnsafeMutablePointer<Float>
    let scratchCapacityFrames: Int
    let tapInputIsInterleaved: Bool
    let outputIsInterleaved: Bool
    let sampleRateHz: Double
    let primeTargetFrames: UInt32
    let maxFillFrames: UInt32
    let timebaseNumer: UInt64
    let timebaseDenom: UInt64

    // Output-thread-only priming state & atomic-like startup gate
    var outputPrimed = false
    var outputCallbackSeen = false

    // Telemetry & impulse timing (trylock only from audio threads)
    var telemetryLock = os_unfair_lock()
    var telemetry = TapTimingTelemetry()
    var tapImpulseArmed = false
    var outputImpulseArmed = false
    var impulseThreshold: Float = 0.08

    init(
        processor: RealtimePeqProcessor,
        ringCapacityFrames: UInt32,
        scratchFrames: Int,
        tapInputIsInterleaved: Bool,
        outputIsInterleaved: Bool,
        sampleRateHz: Double,
        primeTargetFrames: UInt32,
        maxFillFrames: UInt32
    ) {
        self.processor = processor
        self.ring = nah_ring_create(ringCapacityFrames)!
        self.scratchCapacityFrames = max(4096, scratchFrames)
        self.scratchInterleaved = UnsafeMutablePointer<Float>.allocate(capacity: self.scratchCapacityFrames * 2)
        self.scratchInterleaved.initialize(repeating: 0.0, count: self.scratchCapacityFrames * 2)
        self.tapInputIsInterleaved = tapInputIsInterleaved
        self.outputIsInterleaved = outputIsInterleaved
        self.sampleRateHz = sampleRateHz
        self.primeTargetFrames = primeTargetFrames
        self.maxFillFrames = maxFillFrames

        var info = mach_timebase_info_data_t()
        mach_timebase_info(&info)
        self.timebaseNumer = UInt64(info.numer)
        self.timebaseDenom = UInt64(max(1, info.denom))
    }

    deinit {
        scratchInterleaved.deallocate()
        nah_ring_destroy(ring)
    }

    @inline(__always)
    func ticksToNs(_ ticks: UInt64) -> UInt64 {
        (ticks &* timebaseNumer) / timebaseDenom
    }

    func armImpulseDetector(threshold: Float = 0.08) {
        os_unfair_lock_lock(&telemetryLock)
        tapImpulseArmed = true
        outputImpulseArmed = true
        impulseThreshold = threshold
        telemetry.detectedTapInHostNs = 0
        telemetry.detectedTapNowHostNs = 0
        telemetry.detectedOutputNowHostNs = 0
        telemetry.detectedOutputHostNs = 0
        telemetry.detectedTapFrameOffset = -1
        telemetry.detectedOutputFrameOffset = -1
        telemetry.detectedTapPeak = 0.0
        telemetry.detectedOutputPeak = 0.0
        os_unfair_lock_unlock(&telemetryLock)
    }

    func snapshotTiming() -> TapTimingTelemetry {
        os_unfair_lock_lock(&telemetryLock)
        let copy = telemetry
        os_unfair_lock_unlock(&telemetryLock)
        return copy
    }
}

/// Producer C IOProc on the Tap-Only Private Aggregate Device (0 ms extra HAL input buffering).
/// Captures muted system audio -> runs 8-band DF2T PEQ + preamp + limiter -> writes to lock-free SPSC ring.
private let tapCaptureIOProc: AudioDeviceIOProc = {
    (
        _: AudioObjectID,
        inNow: UnsafePointer<AudioTimeStamp>,
        inInputData: UnsafePointer<AudioBufferList>,
        inInputTime: UnsafePointer<AudioTimeStamp>,
        _: UnsafeMutablePointer<AudioBufferList>,
        _: UnsafePointer<AudioTimeStamp>,
        inClientData: UnsafeMutableRawPointer?
    ) -> OSStatus in
    guard let raw = inClientData else { return noErr }
    let ctx = Unmanaged<DualTapIOContext>.fromOpaque(raw).takeUnretainedValue()

    let inBuffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: inInputData))
    guard !inBuffers.isEmpty else { return noErr }

    let floatSize = MemoryLayout<Float>.size
    var processedFrames = 0
    var impulseIdx = -1
    var impulsePeak: Float = 0.0

    if ctx.tapInputIsInterleaved {
        let inBuf = inBuffers[0]
        guard let inPtr = inBuf.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
        let inStride = max(1, Int(inBuf.mNumberChannels))
        let frames = min(ctx.scratchCapacityFrames, Int(inBuf.mDataByteSize) / (floatSize * inStride))
        guard frames > 0 else { return noErr }

        if ctx.tapImpulseArmed {
            let thresh = ctx.impulseThreshold
            for f in 0..<frames {
                let v = abs(inPtr[f * inStride])
                if v >= thresh {
                    impulseIdx = f
                    impulsePeak = v
                    break
                }
            }
        }

        ctx.processor.processInterleavedStereo(
            input: inPtr,
            output: ctx.scratchInterleaved,
            frameCount: frames,
            inputStride: inStride,
            outputStride: 2
        )
        processedFrames = frames
    } else if inBuffers.count >= 2 {
        let inLBuf = inBuffers[0]
        let inRBuf = inBuffers[1]
        guard let inLPtr = inLBuf.mData?.assumingMemoryBound(to: Float.self),
              let inRPtr = inRBuf.mData?.assumingMemoryBound(to: Float.self)
        else { return noErr }
        let frames = min(ctx.scratchCapacityFrames, min(Int(inLBuf.mDataByteSize), Int(inRBuf.mDataByteSize)) / floatSize)
        guard frames > 0 else { return noErr }

        if ctx.tapImpulseArmed {
            let thresh = ctx.impulseThreshold
            for f in 0..<frames {
                let v = abs(inLPtr[f])
                if v >= thresh {
                    impulseIdx = f
                    impulsePeak = v
                    break
                }
            }
        }

        // Pack planar into scratch temporarily or process frame-by-frame into interleaved scratch
        // We can interleave directly into scratchInterleaved first, then process in-place!
        let scratch = ctx.scratchInterleaved
        for f in 0..<frames {
            scratch[f * 2] = inLPtr[f]
            scratch[f * 2 + 1] = inRPtr[f]
        }
        ctx.processor.processInterleavedStereo(
            input: scratch,
            output: scratch,
            frameCount: frames,
            inputStride: 2,
            outputStride: 2
        )
        processedFrames = frames
    } else {
        return noErr
    }

    if !ctx.outputCallbackSeen {
        // Output device (e.g., Bluetooth A2DP cold start) is still waking up; drop pre-start silence cleanly.
        if os_unfair_lock_trylock(&ctx.telemetryLock) {
            ctx.telemetry.tapCallbacks &+= 1
            ctx.telemetry.tapFramesTotal &+= UInt64(processedFrames)
            ctx.telemetry.lastTapBufferFrames = UInt32(processedFrames)
            os_unfair_lock_unlock(&ctx.telemetryLock)
        }
        return noErr
    }

    let written = nah_ring_write_interleaved(ctx.ring, ctx.scratchInterleaved, UInt32(processedFrames))
    let overrun = written < UInt32(processedFrames)
    let fillNow = nah_ring_available_read(ctx.ring)

    if os_unfair_lock_trylock(&ctx.telemetryLock) {
        ctx.telemetry.tapCallbacks &+= 1
        ctx.telemetry.tapFramesTotal &+= UInt64(processedFrames)
        ctx.telemetry.lastTapBufferFrames = UInt32(processedFrames)
        ctx.telemetry.currentRingFillFrames = fillNow
        if fillNow > ctx.telemetry.maxRingFillFrames {
            ctx.telemetry.maxRingFillFrames = fillNow
        }
        if overrun {
            ctx.telemetry.ringOverruns &+= 1
        }
        if ctx.tapImpulseArmed && impulseIdx >= 0 {
            let offsetNs = UInt64(Double(impulseIdx) * 1_000_000_000.0 / max(1.0, ctx.sampleRateHz))
            ctx.telemetry.detectedTapInHostNs = ctx.ticksToNs(inInputTime.pointee.mHostTime) &+ offsetNs
            ctx.telemetry.detectedTapNowHostNs = ctx.ticksToNs(inNow.pointee.mHostTime)
            ctx.telemetry.detectedTapFrameOffset = impulseIdx
            ctx.telemetry.detectedTapPeak = impulsePeak
            ctx.tapImpulseArmed = false
        }
        os_unfair_lock_unlock(&ctx.telemetryLock)
    }

    return noErr
}

/// Consumer C IOProc directly on the target output device (e.g. Nothing Headphone (1)).
/// Reads EQ'd stereo Float32 frames from the lock-free SPSC ring buffer into `outOutputData`.
private let directOutputIOProc: AudioDeviceIOProc = {
    (
        _: AudioObjectID,
        inNow: UnsafePointer<AudioTimeStamp>,
        _: UnsafePointer<AudioBufferList>,
        _: UnsafePointer<AudioTimeStamp>,
        outOutputData: UnsafeMutablePointer<AudioBufferList>,
        outOutputTime: UnsafePointer<AudioTimeStamp>,
        inClientData: UnsafeMutableRawPointer?
    ) -> OSStatus in
    guard let raw = inClientData else { return noErr }
    let ctx = Unmanaged<DualTapIOContext>.fromOpaque(raw).takeUnretainedValue()

    let outBuffers = UnsafeMutableAudioBufferListPointer(outOutputData)
    guard !outBuffers.isEmpty else { return noErr }

    let floatSize = MemoryLayout<Float>.size

    let framesRequested: Int
    if ctx.outputIsInterleaved {
        let outBuf = outBuffers[0]
        let stride = max(1, Int(outBuf.mNumberChannels))
        framesRequested = Int(outBuf.mDataByteSize) / (floatSize * stride)
    } else if outBuffers.count >= 2 {
        framesRequested = min(Int(outBuffers[0].mDataByteSize), Int(outBuffers[1].mDataByteSize)) / floatSize
    } else {
        return noErr
    }
    guard framesRequested > 0 else { return noErr }
    ctx.outputCallbackSeen = true

    var avail = nah_ring_available_read(ctx.ring)

    // Wait briefly at stream startup until ring has at least `primeTargetFrames` buffered.
    // If startup producer filled extra startup silence before the BT output callback woke up,
    // snap cleanly down to `primeTargetFrames` once before unmuting output.
    if !ctx.outputPrimed {
        let minStart = max(ctx.primeTargetFrames, UInt32(framesRequested))
        if avail >= minStart {
            if avail > minStart {
                _ = nah_ring_skip(ctx.ring, avail - minStart)
                avail = nah_ring_available_read(ctx.ring)
            }
            ctx.outputPrimed = true
        } else {
            for i in 0..<outBuffers.count {
                if let data = outBuffers[i].mData {
                    memset(data, 0, Int(outBuffers[i].mDataByteSize))
                }
            }
            if os_unfair_lock_trylock(&ctx.telemetryLock) {
                ctx.telemetry.outputCallbacks &+= 1
                ctx.telemetry.currentRingFillFrames = avail
                os_unfair_lock_unlock(&ctx.telemetryLock)
            }
            return noErr
        }
    }

    // Bounded-latency drift protection: if ring grows past `maxFillFrames`, trim back to `primeTargetFrames`
    var trimmed = false
    if avail > ctx.maxFillFrames {
        let toSkip = avail - ctx.primeTargetFrames
        _ = nah_ring_skip(ctx.ring, toSkip)
        avail = nah_ring_available_read(ctx.ring)
        trimmed = true
    }

    var underrun = false
    var readFrames: UInt32 = 0
    var outImpulseIdx = -1
    var outImpulsePeak: Float = 0.0

    if ctx.outputIsInterleaved {
        let outBuf = outBuffers[0]
        guard let outPtr = outBuf.mData?.assumingMemoryBound(to: Float.self) else { return noErr }
        let stride = max(1, Int(outBuf.mNumberChannels))
        if stride == 2 {
            readFrames = nah_ring_read_interleaved(ctx.ring, outPtr, UInt32(framesRequested))
            if readFrames < UInt32(framesRequested) {
                underrun = true
                ctx.outputPrimed = false // Re-prime 1 clean buffer so jitter cannot cascade
                let remFloats = (framesRequested - Int(readFrames)) * 2
                memset(outPtr.advanced(by: Int(readFrames) * 2), 0, remFloats * floatSize)
            }
        } else {
            let chunk = min(framesRequested, ctx.scratchCapacityFrames)
            readFrames = nah_ring_read_interleaved(ctx.ring, outPtr, UInt32(chunk))
            if readFrames < UInt32(framesRequested) {
                underrun = true
                ctx.outputPrimed = false
            }
        }

        if ctx.outputImpulseArmed {
            let thresh = ctx.impulseThreshold
            for f in 0..<Int(readFrames) {
                let v = abs(outPtr[f * stride])
                if v >= thresh {
                    outImpulseIdx = f
                    outImpulsePeak = v
                    break
                }
            }
        }
    } else if outBuffers.count >= 2 {
        guard let outLPtr = outBuffers[0].mData?.assumingMemoryBound(to: Float.self),
              let outRPtr = outBuffers[1].mData?.assumingMemoryBound(to: Float.self)
        else { return noErr }

        readFrames = nah_ring_read_planar(ctx.ring, outLPtr, outRPtr, UInt32(framesRequested))
        if readFrames < UInt32(framesRequested) {
            underrun = true
            ctx.outputPrimed = false
            let rem = framesRequested - Int(readFrames)
            memset(outLPtr.advanced(by: Int(readFrames)), 0, rem * floatSize)
            memset(outRPtr.advanced(by: Int(readFrames)), 0, rem * floatSize)
        }

        if ctx.outputImpulseArmed {
            let thresh = ctx.impulseThreshold
            for f in 0..<Int(readFrames) {
                let v = abs(outLPtr[f])
                if v >= thresh {
                    outImpulseIdx = f
                    outImpulsePeak = v
                    break
                }
            }
        }
    }

    if os_unfair_lock_trylock(&ctx.telemetryLock) {
        ctx.telemetry.outputCallbacks &+= 1
        ctx.telemetry.outputFramesTotal &+= UInt64(framesRequested)
        ctx.telemetry.lastOutputBufferFrames = UInt32(framesRequested)
        ctx.telemetry.currentRingFillFrames = nah_ring_available_read(ctx.ring)
        if underrun { ctx.telemetry.ringUnderruns &+= 1 }
        if trimmed { ctx.telemetry.ringLatencyTrims &+= 1 }
        if ctx.outputImpulseArmed && outImpulseIdx >= 0 {
            let offsetNs = UInt64(Double(outImpulseIdx) * 1_000_000_000.0 / max(1.0, ctx.sampleRateHz))
            ctx.telemetry.detectedOutputNowHostNs = ctx.ticksToNs(inNow.pointee.mHostTime)
            ctx.telemetry.detectedOutputHostNs = ctx.ticksToNs(outOutputTime.pointee.mHostTime) &+ offsetNs
            ctx.telemetry.detectedOutputFrameOffset = outImpulseIdx
            ctx.telemetry.detectedOutputPeak = outImpulsePeak
            ctx.outputImpulseArmed = false
        }
        os_unfair_lock_unlock(&ctx.telemetryLock)
    }

    return noErr
}

/// Low-latency system-wide parametric EQ engine built on macOS 14.4+ Core Audio Process Taps.
///
/// Architecture (proven on real Bluetooth hardware to avoid Core Audio's 183 ms aggregate double-buffering):
/// 1. Private Process Tap (`CATapMutedWhenTapped`, excluding our own process) on the active output stream
///    (fallback to global stereo tap).
/// 2. Tap-Only Private Aggregate Device (0 ms extra HAL input latency, native output sample rate -> zero SRC!).
/// 3. Double-precision 8-band RBJ DF2T biquad PEQ + clip-free preamp + zero-latency peak safety limiter.
/// 4. C11 lock-free SPSC stereo ring buffer -> Direct Output IOProc on the target output device.
///
/// On app quit or hard crash (`SIGKILL`), `coreaudiod` immediately tears down the private tap & private
/// aggregate device so system audio unmutes instantaneously and never stays muted.
@available(macOS 14.2, *)
public final class ProcessTapEqEngine: @unchecked Sendable {
    private let queue = DispatchQueue(label: "studio.mrsoldz.nothing-audio-hub.tap-engine", qos: .userInitiated)
    private let logger: DiagnosticLogger?

    public let processor = RealtimePeqProcessor(sampleRateHz: 48000.0)

    private var isEqEnabled = false
    private var onlyWhenNothingOutput = true
    private var requestedBufferFrameSize: UInt32? = 256
    private var currentBands: [PeqBand] = []
    private var currentPreampDb: Double? = nil

    // Active Core Audio handles (mutated exclusively on `queue`)
    private var tapID: AudioObjectID = kAudioObjectUnknown
    private var tapAggregateDeviceID: AudioObjectID = kAudioObjectUnknown
    private var tapIOProcID: AudioDeviceIOProcID?
    private var outputDeviceID: AudioObjectID = kAudioObjectUnknown
    private var outputIOProcID: AudioDeviceIOProcID?
    private var ioContext: DualTapIOContext?

    private var activeSession: TapEngineSessionInfo?
    private var state: TapEngineState = .stopped(reason: "Engine idle")

    private var systemListenersInstalled = false
    private var defaultOutputListenerBlock: AudioObjectPropertyListenerBlock?
    private var deviceListListenerBlock: AudioObjectPropertyListenerBlock?
    private var serviceRestartListenerBlock: AudioObjectPropertyListenerBlock?

    private var targetDeviceListenerID: AudioObjectID = kAudioObjectUnknown
    private var targetSampleRateListenerBlock: AudioObjectPropertyListenerBlock?
    private var targetAliveListenerBlock: AudioObjectPropertyListenerBlock?

    private var sleepObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var terminateObserver: NSObjectProtocol?
    private var isSleeping = false

    private var permissionWatchdogTimer: DispatchSourceTimer?
    private var consecutiveSilentWhileOthersOutput = 0
    private var pendingReconcileWorkItem: DispatchWorkItem?
    private var retryWorkItem: DispatchWorkItem?
    private var consecutiveStartRetries = 0
    private static let maxStartRetries = 4

    public var onStateChanged: ((TapEngineState) -> Void)?
    public var onDiagnosticLog: ((String) -> Void)?

    public init(logger: DiagnosticLogger? = nil, onlyWhenNothingOutput: Bool = true) {
        self.logger = logger
        self.onlyWhenNothingOutput = onlyWhenNothingOutput
    }

    deinit {
        stopMonitoringAndEngineSync(reason: "deinit")
    }

    public var currentState: TapEngineState {
        queue.sync { state }
    }

    public func armImpulseDetector(threshold: Float = 0.08) {
        queue.sync {
            ioContext?.armImpulseDetector(threshold: threshold)
        }
    }

    public func snapshotTimingTelemetry() -> TapTimingTelemetry? {
        queue.sync {
            ioContext?.snapshotTiming()
        }
    }

    public func updateEq(bands: [PeqBand], preampDb: Double? = nil) {
        queue.async { [weak self] in
            guard let self else { return }
            self.currentBands = bands
            self.currentPreampDb = preampDb
            if let liveSR = self.activeSession?.sampleRateHz {
                self.processor.configure(
                    bands: bands,
                    preampDb: preampDb,
                    sampleRateHz: liveSR,
                    enabled: true,
                    resetFilterStates: false
                )
                let staged = self.processor.snapshotStagedConfiguration()
                self.log(String(
                    format: "Recalculated biquad coefficients for live %.0f Hz (%d bands, preamp %.1f dB).",
                    staged.sampleRateHz,
                    bands.count,
                    staged.preampDb
                ))
            } else {
                self.log("Staged EQ parameters (\(bands.count) bands; biquads will be computed for live device sample rate on start).")
            }
        }
    }

    public func setPreferredBufferFrameSize(_ frames: UInt32?) {
        queue.async { [weak self] in
            guard let self else { return }
            let changed = self.requestedBufferFrameSize != frames
            self.requestedBufferFrameSize = frames
            if changed && self.isEqEnabled && self.state.isRunning {
                self.reconcileEngineLocked(trigger: "bufferSizeChanged", forceRebuild: true)
            }
        }
    }

    public func setEnabled(_ enabled: Bool) {
        queue.async { [weak self] in
            guard let self else { return }
            self.isEqEnabled = enabled
            if enabled {
                self.installSystemObserversIfNeededLocked()
                self.reconcileEngineLocked(trigger: "setEnabled(true)")
            } else {
                self.teardownPipelineLocked(reason: "EQ disabled")
                self.removeSystemObserversLocked()
            }
        }
    }

    @discardableResult
    public func enableAndWaitForState(timeoutSeconds: Double = 3.0) -> TapEngineState {
        let sem = DispatchSemaphore(value: 0)
        queue.async { [weak self] in
            guard let self else { sem.signal(); return }
            self.isEqEnabled = true
            self.installSystemObserversIfNeededLocked()
            self.reconcileEngineLocked(trigger: "enableAndWait")
            sem.signal()
        }
        _ = sem.wait(timeout: .now() + timeoutSeconds)
        return currentState
    }

    public func stopSync(reason: String = "Stopped by caller") {
        stopMonitoringAndEngineSync(reason: reason)
    }

    private func stopMonitoringAndEngineSync(reason: String) {
        queue.sync {
            isEqEnabled = false
            consecutiveStartRetries = 0
            cancelPendingTimersLocked()
            teardownPipelineLocked(reason: reason, keepTargetObservers: false)
            removeSystemObserversLocked()
        }
    }

    // MARK: - Core Reconciliation

    private func scheduleDebouncedReconcileLocked(trigger: String, delaySeconds: Double = 0.25) {
        pendingReconcileWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.reconcileEngineLocked(trigger: trigger)
        }
        pendingReconcileWorkItem = item
        queue.asyncAfter(deadline: .now() + delaySeconds, execute: item)
    }

    private func cancelPendingTimersLocked() {
        pendingReconcileWorkItem?.cancel()
        pendingReconcileWorkItem = nil
        retryWorkItem?.cancel()
        retryWorkItem = nil
    }

    private func scheduleRetryIfAppropriateLocked(reason: String) {
        guard isEqEnabled && !isSleeping else { return }
        guard consecutiveStartRetries < Self.maxStartRetries else { return }
        consecutiveStartRetries += 1
        let attempt = consecutiveStartRetries
        log("Scheduling automatic engine retry #\(attempt)/\(Self.maxStartRetries) in 1.0 s after: \(reason)")
        retryWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            self?.reconcileEngineLocked(trigger: "autoRetry#\(attempt)")
        }
        retryWorkItem = item
        queue.asyncAfter(deadline: .now() + 1.0, execute: item)
    }

    private func reconcileEngineLocked(trigger: String, forceRebuild: Bool = false) {
        pendingReconcileWorkItem?.cancel()
        pendingReconcileWorkItem = nil

        if !isEqEnabled {
            consecutiveStartRetries = 0
            cancelPendingTimersLocked()
            teardownPipelineLocked(reason: "EQ disabled (\(trigger))", keepTargetObservers: false)
            return
        }

        if isSleeping {
            consecutiveStartRetries = 0
            cancelPendingTimersLocked()
            teardownPipelineLocked(reason: "System sleeping (\(trigger))", keepTargetObservers: false)
            return
        }

        guard let defaultOutID = CoreAudioHelpers.defaultOutputDeviceID(),
              let info = CoreAudioHelpers.deviceInfo(for: defaultOutID)
        else {
            teardownPipelineLocked(reason: "No default output device (\(trigger))", keepTargetObservers: false)
            return
        }

        guard info.isAlive else {
            teardownPipelineLocked(reason: "Output device not alive (\(trigger))", keepTargetObservers: false)
            return
        }

        if onlyWhenNothingOutput && info.matchedNothingModel == nil {
            consecutiveStartRetries = 0
            teardownPipelineLocked(reason: "Default output is \"\(info.name)\", not a Nothing headphone (\(trigger))", keepTargetObservers: false)
            return
        }

        // Keep observing sample-rate / alive changes on our Nothing output even while paused for HFP voice call
        // so we resume automatically the instant the voice call ends and A2DP 44.1 kHz stereo returns!
        if targetDeviceListenerID != info.deviceID {
            installTargetDeviceObserversLocked(deviceID: info.deviceID)
        }

        guard info.outputChannelCount >= 2 else {
            teardownPipelineLocked(
                reason: "Output device \"\(info.name)\" has \(info.outputChannelCount) output channel(s) (voice/HFP mode); pausing EQ (\(trigger))",
                keepTargetObservers: true
            )
            return
        }

        // Bluetooth A2DP music runs at >= 44100 Hz; HFP/SCO voice calls run at 8/16/24/32 kHz.
        // Pause EQ cleanly during voice calls and resume automatically when 44.1 kHz+ returns.
        if info.nominalSampleRate < 44100.0 {
            teardownPipelineLocked(
                reason: "Output sample rate \(Int(info.nominalSampleRate)) Hz (voice/HFP call mode); pausing EQ (\(trigger))",
                keepTargetObservers: true
            )
            return
        }

        if !forceRebuild,
           case .running(let session) = state,
           outputDeviceID == info.deviceID,
           abs(session.sampleRateHz - info.nominalSampleRate) < 1.0
        {
            return
        }

        log("Starting/rebuilding low-latency process tap EQ on \"\(info.name)\" (\(info.transportDescription), \(Int(info.nominalSampleRate)) Hz) [trigger=\(trigger)]...")
        startPipelineLocked(for: info)
    }

    private func startPipelineLocked(for target: CoreAudioDeviceInfo) {
        teardownPipelineLocked(reason: "Reconfiguring for \(target.name)", emitStopped: false, keepTargetObservers: true)
        setStateLocked(.starting)

        let myPID = getpid()
        let myProcessObj = CoreAudioHelpers.translatePIDToProcessObjectID(myPID)
        let excludedProcesses: [AudioObjectID] = myProcessObj.map { [$0] } ?? []

        // 1. Prefer device-stream global-exclude tap (taps all other processes destined for target output stream 0
        //    at target's exact native sample rate with 0 SRC and 0 ms extra HAL latency).
        //    Fallback to stereoGlobalTapButExcludeProcesses if needed.
        var tapMode = "device-stream-0"
        var tapDesc = CATapDescription(excludingProcesses: excludedProcesses, deviceUID: target.uid, stream: 0)
        tapDesc.name = "Nothing Audio Hub EQ Tap"
        tapDesc.uuid = UUID()
        tapDesc.isPrivate = true
        tapDesc.muteBehavior = .mutedWhenTapped

        var newTapID = AudioObjectID(kAudioObjectUnknown)
        var tapStatus = AudioHardwareCreateProcessTap(tapDesc, &newTapID)
        if tapStatus != noErr || newTapID == kAudioObjectUnknown {
            tapMode = "global-stereo-fallback"
            tapDesc = CATapDescription(stereoGlobalTapButExcludeProcesses: excludedProcesses)
            tapDesc.name = "Nothing Audio Hub EQ Tap"
            tapDesc.uuid = UUID()
            tapDesc.isPrivate = true
            tapDesc.muteBehavior = .mutedWhenTapped
            tapStatus = AudioHardwareCreateProcessTap(tapDesc, &newTapID)
        }

        if tapStatus != noErr || newTapID == kAudioObjectUnknown {
            let formatted = CoreAudioHelpers.formatOSStatus(tapStatus)
            logger?.logError("TAP", code: tapStatus, "AudioHardwareCreateProcessTap failed: \(formatted)")
            log("AudioHardwareCreateProcessTap failed: \(formatted)")
            if tapStatus == kAudioHardwareIllegalOperationError || tapStatus == -66748 || tapStatus == -50 {
                setStateLocked(.permissionDenied(detail: "Audio capture denied or unavailable (\(formatted))."))
            } else {
                setStateLocked(.error(tapStatus, "AudioHardwareCreateProcessTap failed (\(formatted))."))
            }
            return
        }
        tapID = newTapID

        var ownExcluded = !excludedProcesses.isEmpty
        if !ownExcluded, let lateProcessObj = CoreAudioHelpers.translatePIDToProcessObjectID(myPID) {
            tapDesc.processes = [lateProcessObj]
            var descAddr = AudioObjectPropertyAddress(
                mSelector: kAudioTapPropertyDescription,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var updatedDesc: Unmanaged<CATapDescription>? = Unmanaged.passUnretained(tapDesc)
            let updStatus = AudioObjectSetPropertyData(
                newTapID,
                &descAddr,
                0,
                nil,
                UInt32(MemoryLayout<Unmanaged<CATapDescription>?>.size),
                &updatedDesc
            )
            if updStatus == noErr {
                ownExcluded = true
                log("Resolved own ProcessObjectID (\(lateProcessObj)) after tap creation and excluded it.")
            }
        }

        guard ownExcluded else {
            logger?.logError("TAP", code: nil, "Could not resolve own Core Audio ProcessObjectID; refusing to start tap.")
            teardownPipelineLocked(reason: "Own ProcessObjectID unavailable", emitStopped: false)
            setStateLocked(.error(kAudioHardwareUnspecifiedError, "Could not exclude own process from tap."))
            return
        }

        let resolvedTapUID = CoreAudioHelpers.tapUID(for: newTapID) ?? tapDesc.uuid.uuidString
        let tapFormat = CoreAudioHelpers.tapFormat(for: newTapID)
        let tapSR = tapFormat?.mSampleRate ?? target.nominalSampleRate
        let tapChannels = tapFormat?.mChannelsPerFrame ?? 2

        // 2. Create Tap-Only Private Aggregate Device (NO Bluetooth subdevice or clock device -> 0 ms tap latency!)
        let aggUID = "studio.mrsoldz.nothing-audio-hub.tap-agg.\(UUID().uuidString)"
        let aggDesc: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Nothing Audio Hub Tap",
            kAudioAggregateDeviceUIDKey: aggUID,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: false,
            kAudioAggregateDeviceTapListKey: [
                [
                    kAudioSubTapUIDKey: resolvedTapUID,
                    kAudioSubTapDriftCompensationKey: false,
                ]
            ],
        ]

        var newAggID = AudioObjectID(kAudioObjectUnknown)
        let aggStatus = AudioHardwareCreateAggregateDevice(aggDesc as CFDictionary, &newAggID)
        if aggStatus != noErr || newAggID == kAudioObjectUnknown {
            let formatted = CoreAudioHelpers.formatOSStatus(aggStatus)
            logger?.logError("TAP", code: aggStatus, "AudioHardwareCreateAggregateDevice failed: \(formatted)")
            teardownPipelineLocked(reason: "Tap aggregate creation failed", emitStopped: false, keepTargetObservers: true)
            setStateLocked(.error(aggStatus, "AudioHardwareCreateAggregateDevice failed (\(formatted))."))
            scheduleRetryIfAppropriateLocked(reason: "Aggregate creation \(formatted)")
            return
        }
        tapAggregateDeviceID = newAggID

        // Apply matching low-latency buffer frame size on BOTH the tap aggregate and output device
        if let requested = requestedBufferFrameSize {
            if let tapRange = CoreAudioHelpers.bufferFrameSizeRange(deviceID: newAggID) {
                let clampedTap = UInt32(min(max(Double(requested), tapRange.lowerBound), tapRange.upperBound))
                _ = CoreAudioHelpers.setBufferFrameSize(deviceID: newAggID, frames: clampedTap)
            }
            if let outRange = CoreAudioHelpers.bufferFrameSizeRange(deviceID: target.deviceID) {
                let clampedOut = UInt32(min(max(Double(requested), outRange.lowerBound), outRange.upperBound))
                _ = CoreAudioHelpers.setBufferFrameSize(deviceID: target.deviceID, frames: clampedOut)
            }
        }

        let aggSR = CoreAudioHelpers.float64Property(objectID: newAggID, selector: kAudioDevicePropertyNominalSampleRate)
            ?? tapSR
        let tapInBuffers = CoreAudioHelpers.streamConfigurationBuffers(deviceID: newAggID, scope: kAudioDevicePropertyScopeInput)
        let targetOutBuffers = CoreAudioHelpers.streamConfigurationBuffers(deviceID: target.deviceID, scope: kAudioDevicePropertyScopeOutput)

        guard !tapInBuffers.isEmpty, !targetOutBuffers.isEmpty else {
            let msg = "Unexpected stream layout (tapIn=\(tapInBuffers), targetOut=\(targetOutBuffers))."
            logger?.logError("TAP", code: nil, msg)
            teardownPipelineLocked(reason: msg, emitStopped: false)
            setStateLocked(.error(kAudioHardwareBadDeviceError, msg))
            return
        }

        let tapInputInterleaved = tapInBuffers[0] >= 2
        let outputInterleaved = targetOutBuffers[0] >= 2
        let tapBufFrames = CoreAudioHelpers.uint32Property(objectID: newAggID, selector: kAudioDevicePropertyBufferFrameSize) ?? 256
        let outBufFrames = CoreAudioHelpers.uint32Property(objectID: target.deviceID, selector: kAudioDevicePropertyBufferFrameSize) ?? 256

        // 3. Configure real-time 8-band DF2T PEQ processor at exact live aggregate sample rate
        processor.configure(
            bands: currentBands,
            preampDb: currentPreampDb,
            sampleRateHz: aggSR,
            enabled: true,
            resetFilterStates: true
        )
        processor.resetTelemetry()
        let liveCfg = processor.snapshotStagedConfiguration()
        log(String(
            format: "Calculated biquad coefficients for live device rate %.0f Hz (%d bands, preamp %.1f dB).",
            liveCfg.sampleRateHz,
            currentBands.count,
            liveCfg.preampDb
        ))

        // 4. Create lock-free SPSC ring buffer & shared DualTapIOContext
        let baseBuf = max(tapBufFrames, outBufFrames)
        let primeFrames = baseBuf // 1 buffer cycle (~5.8 ms at 256 frames / 44.1 kHz)
        let maxFill = max(baseBuf * 4, 2048)
        let ctx = DualTapIOContext(
            processor: processor,
            ringCapacityFrames: 8192,
            scratchFrames: Int(max(4096, baseBuf * 2)),
            tapInputIsInterleaved: tapInputInterleaved,
            outputIsInterleaved: outputInterleaved,
            sampleRateHz: aggSR,
            primeTargetFrames: primeFrames,
            maxFillFrames: maxFill
        )
        ioContext = ctx

        // 5. Attach Producer IOProc to Tap-Only Aggregate Device
        var newTapProcID: AudioDeviceIOProcID?
        let tapProcRc = AudioDeviceCreateIOProcID(
            newAggID,
            tapCaptureIOProc,
            Unmanaged.passUnretained(ctx).toOpaque(),
            &newTapProcID
        )
        guard tapProcRc == noErr, let validTapProc = newTapProcID else {
            let formatted = CoreAudioHelpers.formatOSStatus(tapProcRc)
            logger?.logError("TAP", code: tapProcRc, "Tap AudioDeviceCreateIOProcID failed: \(formatted)")
            teardownPipelineLocked(reason: "Tap IOProc creation failed", emitStopped: false)
            setStateLocked(.error(tapProcRc, "Tap AudioDeviceCreateIOProcID failed (\(formatted))."))
            return
        }
        tapIOProcID = validTapProc

        // 6. Attach Consumer IOProc directly to target output device (Nothing Headphone (1))
        var newOutProcID: AudioDeviceIOProcID?
        let outProcRc = AudioDeviceCreateIOProcID(
            target.deviceID,
            directOutputIOProc,
            Unmanaged.passUnretained(ctx).toOpaque(),
            &newOutProcID
        )
        guard outProcRc == noErr, let validOutProc = newOutProcID else {
            let formatted = CoreAudioHelpers.formatOSStatus(outProcRc)
            logger?.logError("TAP", code: outProcRc, "Output AudioDeviceCreateIOProcID failed: \(formatted)")
            teardownPipelineLocked(reason: "Output IOProc creation failed", emitStopped: false)
            setStateLocked(.error(outProcRc, "Output AudioDeviceCreateIOProcID failed (\(formatted))."))
            return
        }
        outputDeviceID = target.deviceID
        outputIOProcID = validOutProc

        // 7. Start direct output consumer FIRST (so BT A2DP radio wakes up cleanly), then tap producer
        let startOutRc = AudioDeviceStart(target.deviceID, validOutProc)
        guard startOutRc == noErr else {
            let formatted = CoreAudioHelpers.formatOSStatus(startOutRc)
            logger?.logError("TAP", code: startOutRc, "Output AudioDeviceStart failed: \(formatted)")
            teardownPipelineLocked(reason: "Output start failed", emitStopped: false, keepTargetObservers: true)
            setStateLocked(.error(startOutRc, "Output AudioDeviceStart failed (\(formatted))."))
            scheduleRetryIfAppropriateLocked(reason: "Output AudioDeviceStart \(formatted)")
            return
        }

        let startTapRc = AudioDeviceStart(newAggID, validTapProc)
        guard startTapRc == noErr else {
            let formatted = CoreAudioHelpers.formatOSStatus(startTapRc)
            logger?.logError("TAP", code: startTapRc, "Tap AudioDeviceStart failed: \(formatted)")
            teardownPipelineLocked(reason: "Tap start failed", emitStopped: false, keepTargetObservers: true)
            setStateLocked(.error(startTapRc, "Tap AudioDeviceStart failed (\(formatted))."))
            scheduleRetryIfAppropriateLocked(reason: "Tap AudioDeviceStart \(formatted)")
            return
        }

        consecutiveStartRetries = 0
        retryWorkItem?.cancel()
        retryWorkItem = nil
        if targetDeviceListenerID != target.deviceID {
            installTargetDeviceObserversLocked(deviceID: target.deviceID)
        }

        let tapAggInLat = CoreAudioHelpers.latencyMetrics(deviceID: newAggID, scope: kAudioDevicePropertyScopeInput)
        let freshOutLat = CoreAudioHelpers.latencyMetrics(deviceID: target.deviceID, scope: kAudioDevicePropertyScopeOutput)

        let session = TapEngineSessionInfo(
            targetDeviceName: target.name,
            targetDeviceTransport: target.transportDescription,
            matchedNothingModel: target.matchedNothingModel,
            tapMode: tapMode,
            sampleRateHz: aggSR,
            tapFormatSampleRateHz: tapSR,
            tapFormatChannels: tapChannels,
            tapBufferFrameSize: tapBufFrames,
            outputBufferFrameSize: outBufFrames,
            targetOutputLatency: freshOutLat,
            tapAggregateInputLatency: tapAggInLat,
            ownProcessExcluded: ownExcluded
        )
        activeSession = session
        startPermissionWatchdogLocked()
        setStateLocked(.running(session))

        log(String(
            format: "Tap EQ RUNNING [%@] on \"%@\" (%@, %.0f Hz, tapBuf=%u, outBuf=%u [%.2f ms], tapAggLat=%.2f ms).",
            tapMode,
            target.name,
            target.transportDescription,
            aggSR,
            tapBufFrames,
            outBufFrames,
            session.bufferCycleMs,
            tapAggInLat.totalHardwarePathMs
        ))
    }

    private func teardownPipelineLocked(
        reason: String,
        emitStopped: Bool = true,
        coreAudioRestarted: Bool = false,
        keepTargetObservers: Bool = false
    ) {
        let hadActiveResources = (tapID != kAudioObjectUnknown)
            || (tapAggregateDeviceID != kAudioObjectUnknown)
            || (tapIOProcID != nil)
            || (outputIOProcID != nil)
            || state.isRunning

        stopPermissionWatchdogLocked()
        if !keepTargetObservers {
            removeTargetDeviceObserversLocked()
        }

        if !coreAudioRestarted {
            if outputDeviceID != kAudioObjectUnknown, let outProc = outputIOProcID {
                _ = AudioDeviceStop(outputDeviceID, outProc)
                _ = AudioDeviceDestroyIOProcID(outputDeviceID, outProc)
            }
            if tapAggregateDeviceID != kAudioObjectUnknown, let tapProc = tapIOProcID {
                _ = AudioDeviceStop(tapAggregateDeviceID, tapProc)
                _ = AudioDeviceDestroyIOProcID(tapAggregateDeviceID, tapProc)
            }
            if tapAggregateDeviceID != kAudioObjectUnknown {
                _ = AudioHardwareDestroyAggregateDevice(tapAggregateDeviceID)
            }
            if tapID != kAudioObjectUnknown {
                _ = AudioHardwareDestroyProcessTap(tapID)
            }
        }

        outputIOProcID = nil
        outputDeviceID = kAudioObjectUnknown
        tapIOProcID = nil
        tapAggregateDeviceID = kAudioObjectUnknown
        tapID = kAudioObjectUnknown
        ioContext = nil
        activeSession = nil

        if emitStopped && hadActiveResources {
            log("Tap EQ STOPPED: \(reason)")
            setStateLocked(.stopped(reason: reason))
        }
    }

    // MARK: - Silent-Tap TCC Permission Watchdog

    private func startPermissionWatchdogLocked() {
        stopPermissionWatchdogLocked()
        consecutiveSilentWhileOthersOutput = 0

        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            guard self.state.isRunning else {
                self.stopPermissionWatchdogLocked()
                return
            }

            let telemetry = self.processor.snapshotTelemetry()
            if telemetry.nonSilentCallbacks > 0 {
                self.log("Audio capture permission verified (non-silent audio frames captured); disabling watchdog.")
                self.stopPermissionWatchdogLocked()
                return
            }

            let otherOutputApps = CoreAudioHelpers.otherOutputtingProcessCount(excludingPID: getpid())
            if otherOutputApps > 0 {
                self.consecutiveSilentWhileOthersOutput += 1
                if self.consecutiveSilentWhileOthersOutput >= 2 {
                    let msg = "System audio capture appears denied (0 non-silent samples captured while \(otherOutputApps) other app(s) are outputting audio). Grant System Audio Recording permission in System Settings > Privacy & Security."
                    self.logger?.logError("TAP", code: nil, msg)
                    self.log(msg)
                    self.teardownPipelineLocked(reason: "Audio capture permission denied (silent tap)", emitStopped: false)
                    self.setStateLocked(.permissionDenied(detail: msg))
                }
            } else {
                self.consecutiveSilentWhileOthersOutput = 0
            }
        }
        permissionWatchdogTimer = timer
        timer.resume()
    }

    private func stopPermissionWatchdogLocked() {
        permissionWatchdogTimer?.cancel()
        permissionWatchdogTimer = nil
        consecutiveSilentWhileOthersOutput = 0
    }

    // MARK: - Core Audio & System Observers

    private func installSystemObserversIfNeededLocked() {
        guard !systemListenersInstalled else { return }
        systemListenersInstalled = true

        let sysObj = AudioObjectID(kAudioObjectSystemObject)

        var defaultOutAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let defaultOutBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleDebouncedReconcileLocked(trigger: "defaultOutputChanged", delaySeconds: 0.15)
        }
        if AudioObjectAddPropertyListenerBlock(sysObj, &defaultOutAddr, queue, defaultOutBlock) == noErr {
            defaultOutputListenerBlock = defaultOutBlock
        }

        var devicesAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let devicesBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleDebouncedReconcileLocked(trigger: "deviceListChanged", delaySeconds: 0.25)
        }
        if AudioObjectAddPropertyListenerBlock(sysObj, &devicesAddr, queue, devicesBlock) == noErr {
            deviceListListenerBlock = devicesBlock
        }

        var restartAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyServiceRestarted,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let restartBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            guard let self else { return }
            self.log("coreaudiod service restarted; resetting HAL handles and reconciling.")
            self.teardownPipelineLocked(reason: "coreaudiod restarted", coreAudioRestarted: true)
            self.queue.asyncAfter(deadline: .now() + 1.0) { [weak self] in
                self?.reconcileEngineLocked(trigger: "postCoreAudioRestart")
            }
        }
        if AudioObjectAddPropertyListenerBlock(sysObj, &restartAddr, queue, restartBlock) == noErr {
            serviceRestartListenerBlock = restartBlock
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        sleepObserver = wsCenter.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.queue.async { [weak self] in
                guard let self else { return }
                self.isSleeping = true
                self.teardownPipelineLocked(reason: "System going to sleep")
            }
        }

        wakeObserver = wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.queue.async { [weak self] in
                guard let self else { return }
                self.isSleeping = false
                self.log("System woke from sleep; scheduling reconnect after Bluetooth/audio settle.")
                self.queue.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                    self?.reconcileEngineLocked(trigger: "didWake")
                }
            }
        }

        terminateObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.stopSync(reason: "Application terminating")
        }
    }

    private func removeSystemObserversLocked() {
        guard systemListenersInstalled else { return }
        systemListenersInstalled = false

        let sysObj = AudioObjectID(kAudioObjectSystemObject)

        if let block = defaultOutputListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDefaultOutputDevice,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(sysObj, &addr, queue, block)
            defaultOutputListenerBlock = nil
        }

        if let block = deviceListListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyDevices,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(sysObj, &addr, queue, block)
            deviceListListenerBlock = nil
        }

        if let block = serviceRestartListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioHardwarePropertyServiceRestarted,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(sysObj, &addr, queue, block)
            serviceRestartListenerBlock = nil
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        if let obs = sleepObserver {
            wsCenter.removeObserver(obs)
            sleepObserver = nil
        }
        if let obs = wakeObserver {
            wsCenter.removeObserver(obs)
            wakeObserver = nil
        }
        if let obs = terminateObserver {
            NotificationCenter.default.removeObserver(obs)
            terminateObserver = nil
        }
    }

    private func installTargetDeviceObserversLocked(deviceID: AudioObjectID) {
        removeTargetDeviceObserversLocked()
        targetDeviceListenerID = deviceID

        var srAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyNominalSampleRate,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let srBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.scheduleDebouncedReconcileLocked(trigger: "sampleRateChanged", delaySeconds: 0.25)
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &srAddr, queue, srBlock) == noErr {
            targetSampleRateListenerBlock = srBlock
        }

        var aliveAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyDeviceIsAlive,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let aliveBlock: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            self?.reconcileEngineLocked(trigger: "deviceIsAliveChanged")
        }
        if AudioObjectAddPropertyListenerBlock(deviceID, &aliveAddr, queue, aliveBlock) == noErr {
            targetAliveListenerBlock = aliveBlock
        }
    }

    private func removeTargetDeviceObserversLocked() {
        guard targetDeviceListenerID != kAudioObjectUnknown else { return }
        let devID = targetDeviceListenerID
        targetDeviceListenerID = kAudioObjectUnknown

        if let block = targetSampleRateListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyNominalSampleRate,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(devID, &addr, queue, block)
            targetSampleRateListenerBlock = nil
        }

        if let block = targetAliveListenerBlock {
            var addr = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyDeviceIsAlive,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            AudioObjectRemovePropertyListenerBlock(devID, &addr, queue, block)
            targetAliveListenerBlock = nil
        }
    }

    private func setStateLocked(_ newState: TapEngineState) {
        state = newState
        let cb = onStateChanged
        DispatchQueue.main.async {
            cb?(newState)
        }
    }

    private func log(_ msg: String) {
        logger?.logInfo("TAP", msg)
        let sanitized = DiagnosticLogger.sanitize(msg)
        let cb = onDiagnosticLog
        DispatchQueue.main.async {
            cb?(sanitized)
        }
    }
}
