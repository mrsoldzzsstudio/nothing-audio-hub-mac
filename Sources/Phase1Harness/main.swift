import AppKit
import AudioToolbox
import CoreAudio
import Darwin
import Foundation
import NothingAudioHubCore
import NothingAudioHubHardware

let args = Array(CommandLine.arguments.dropFirst())
let command = args.first ?? "--rfcomm-test"

var outFileHandle: FileHandle?
if let idx = args.firstIndex(of: "--out"), idx + 1 < args.count {
    let path = args[idx + 1]
    FileManager.default.createFile(atPath: path, contents: nil)
    outFileHandle = FileHandle(forWritingAtPath: path)
}

func emit(_ line: String) {
    print(line)
    fflush(stdout)
    if let handle = outFileHandle, let data = (line + "\n").data(using: .utf8) {
        try? handle.write(contentsOf: data)
        try? handle.synchronize()
    }
}

func hostTicksToNs(_ ticks: UInt64) -> UInt64 {
    var info = mach_timebase_info_data_t()
    mach_timebase_info(&info)
    guard info.denom != 0 else { return ticks }
    return (ticks &* UInt64(info.numer)) / UInt64(info.denom)
}

let logger = DiagnosticLogger()
logger.ensureLogFileExists(versionBanner: "NOTHING AUDIO HUB macOS Phase 1 Harness")

// MARK: - Process Metrics Helpers

struct ProcessMetricsSnapshot {
    let physicalFootprintMB: Double
    let residentMB: Double
    let totalCpuSeconds: Double
    let interruptWakeups: Int32
    let idleWakeups: Int32
}

func sampleProcessMetrics() -> ProcessMetricsSnapshot {
    var vmInfo = task_vm_info_data_t()
    var vmCount = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let vmKr = withUnsafeMutablePointer(to: &vmInfo) { ptr in
        ptr.withMemoryRebound(to: integer_t.self, capacity: Int(vmCount)) { intPtr in
            task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &vmCount)
        }
    }
    let physMB = vmKr == KERN_SUCCESS ? Double(vmInfo.phys_footprint) / (1024.0 * 1024.0) : 0.0
    let resMB = vmKr == KERN_SUCCESS ? Double(vmInfo.resident_size) / (1024.0 * 1024.0) : 0.0

    var usage = rusage()
    getrusage(RUSAGE_SELF, &usage)
    let userSec = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000.0
    let sysSec = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000.0

    var powerInfo = task_power_info_data_t()
    var powerCount = mach_msg_type_number_t(MemoryLayout<task_power_info_data_t>.size / MemoryLayout<natural_t>.size)
    let pKr = withUnsafeMutablePointer(to: &powerInfo) { ptr in
        ptr.withMemoryRebound(to: integer_t.self, capacity: Int(powerCount)) { intPtr in
            task_info(mach_task_self_, task_flavor_t(TASK_POWER_INFO), intPtr, &powerCount)
        }
    }
    let intWake = pKr == KERN_SUCCESS ? Int32(powerInfo.task_interrupt_wakeups) : 0
    let idleWake = pKr == KERN_SUCCESS ? Int32(powerInfo.task_platform_idle_wakeups) : 0

    return ProcessMetricsSnapshot(
        physicalFootprintMB: physMB,
        residentMB: resMB,
        totalCpuSeconds: userSec + sysSec,
        interruptWakeups: intWake,
        idleWakeups: idleWake
    )
}

func activeSystemTapCount() -> Int {
    var addr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyTapList,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var size: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr else {
        return -1
    }
    return Int(size) / MemoryLayout<AudioObjectID>.size
}

// MARK: - Test WAV Generator

func writeGentleStereoSineWav(to url: URL, frequencyHz: Double, durationSeconds: Double, sampleRate: Int = 44100, amplitudeDbFs: Double = -26.0) throws {
    let numChannels: UInt16 = 2
    let bitsPerSample: UInt16 = 16
    let numFrames = Int(Double(sampleRate) * durationSeconds)
    let dataByteCount = UInt32(numFrames * Int(numChannels) * Int(bitsPerSample / 8))
    let amp = pow(10.0, amplitudeDbFs / 20.0) * 32767.0
    let fadeFrames = min(numFrames / 4, Int(Double(sampleRate) * 0.03))

    var wav = Data()
    wav.reserveCapacity(44 + Int(dataByteCount))

    func appendUInt32LE(_ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) }
    }
    func appendUInt16LE(_ v: UInt16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { wav.append(contentsOf: $0) }
    }

    wav.append(contentsOf: "RIFF".utf8)
    appendUInt32LE(36 + dataByteCount)
    wav.append(contentsOf: "WAVE".utf8)
    wav.append(contentsOf: "fmt ".utf8)
    appendUInt32LE(16)
    appendUInt16LE(1)
    appendUInt16LE(numChannels)
    appendUInt32LE(UInt32(sampleRate))
    appendUInt32LE(UInt32(sampleRate) * UInt32(numChannels) * UInt32(bitsPerSample / 8))
    appendUInt16LE(numChannels * (bitsPerSample / 8))
    appendUInt16LE(bitsPerSample)
    wav.append(contentsOf: "data".utf8)
    appendUInt32LE(dataByteCount)

    for i in 0..<numFrames {
        var env = 1.0
        if i < fadeFrames {
            env = Double(i) / Double(max(1, fadeFrames))
        } else if i >= numFrames - fadeFrames {
            env = Double(numFrames - 1 - i) / Double(max(1, fadeFrames))
        }
        let sample = Int16(max(-32767.0, min(32767.0, sin(2.0 * Double.pi * frequencyHz * Double(i) / Double(sampleRate)) * amp * env)))
        var le = sample.littleEndian
        withUnsafeBytes(of: &le) { bytes in
            wav.append(contentsOf: bytes)
            wav.append(contentsOf: bytes)
        }
    }

    try wav.write(to: url, options: .atomic)
}

func spawnAfplay(wavURL: URL) -> Process? {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
    proc.arguments = [wavURL.path]
    do {
        try proc.run()
        return proc
    } catch {
        emit("WARN: Could not launch /usr/bin/afplay: \(error.localizedDescription)")
        return nil
    }
}

func setDefaultOutputDevice(_ deviceID: AudioObjectID) -> OSStatus {
    var addr = AudioObjectPropertyAddress(
        mSelector: kAudioHardwarePropertyDefaultOutputDevice,
        mScope: kAudioObjectPropertyScopeGlobal,
        mElement: kAudioObjectPropertyElementMain
    )
    var id = deviceID
    return AudioObjectSetPropertyData(
        AudioObjectID(kAudioObjectSystemObject),
        &addr,
        0,
        nil,
        UInt32(MemoryLayout<AudioObjectID>.size),
        &id
    )
}

// MARK: - Impulse Emitter Child Process

final class ImpulseEmitterContext {
    var callbacksRemainingBeforePulse = 15
    var emitted = false
    var emitNowHostNs: UInt64 = 0
    var emitOutputHostNs: UInt64 = 0
    var done = false
}

private let emitterIOProc: AudioDeviceIOProc = {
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
    let ctx = Unmanaged<ImpulseEmitterContext>.fromOpaque(raw).takeUnretainedValue()
    let outBuffers = UnsafeMutableAudioBufferListPointer(outOutputData)

    for i in 0..<outBuffers.count {
        if let data = outBuffers[i].mData {
            memset(data, 0, Int(outBuffers[i].mDataByteSize))
        }
    }

    if ctx.callbacksRemainingBeforePulse > 0 {
        ctx.callbacksRemainingBeforePulse -= 1
        return noErr
    }

    if !ctx.emitted {
        ctx.emitted = true
        ctx.emitNowHostNs = hostTicksToNs(inNow.pointee.mHostTime)
        ctx.emitOutputHostNs = hostTicksToNs(outOutputTime.pointee.mHostTime)

        if !outBuffers.isEmpty, let ptr = outBuffers[0].mData?.assumingMemoryBound(to: Float.self) {
            let stride = max(1, Int(outBuffers[0].mNumberChannels))
            let frames = Int(outBuffers[0].mDataByteSize) / (MemoryLayout<Float>.size * stride)
            let pulseLen = min(16, frames)
            for f in 0..<pulseLen {
                ptr[f * stride] = 0.25
                if stride >= 2 { ptr[f * stride + 1] = 0.25 }
            }
            if stride == 1, outBuffers.count >= 2, let ptrR = outBuffers[1].mData?.assumingMemoryBound(to: Float.self) {
                for f in 0..<pulseLen { ptrR[f] = 0.25 }
            }
        }
    } else {
        ctx.done = true
    }

    return noErr
}

func runImpulseEmitter() -> Int32 {
    guard let defOut = CoreAudioHelpers.defaultOutputDeviceID() else {
        print("EMIT_ERROR no_default_output")
        return 1
    }

    let ctx = ImpulseEmitterContext()
    var procID: AudioDeviceIOProcID?
    let createRc = AudioDeviceCreateIOProcID(
        defOut,
        emitterIOProc,
        Unmanaged.passUnretained(ctx).toOpaque(),
        &procID
    )
    guard createRc == noErr, let validProc = procID else {
        print("EMIT_ERROR create_ioproc \(createRc)")
        return 2
    }

    let startRc = AudioDeviceStart(defOut, validProc)
    guard startRc == noErr else {
        _ = AudioDeviceDestroyIOProcID(defOut, validProc)
        print("EMIT_ERROR start \(startRc)")
        return 3
    }

    let deadline = Date().addingTimeInterval(2.0)
    while !ctx.done && Date() < deadline {
        usleep(10_000)
    }
    usleep(120_000)

    _ = AudioDeviceStop(defOut, validProc)
    _ = AudioDeviceDestroyIOProcID(defOut, validProc)

    if ctx.emitted {
        print("EMIT_OK nowNs=\(ctx.emitNowHostNs) outNs=\(ctx.emitOutputHostNs)")
        return 0
    } else {
        print("EMIT_ERROR timeout")
        return 4
    }
}

// MARK: - True End-to-End Added Latency Measurement (Dual-IOProc)

@available(macOS 14.4, *)
@MainActor
func runLatencySweep(bufferSizes: [UInt32]) async -> Int32 {
    emit("=== NOTHING AUDIO HUB — Low-Latency Dual-IOProc Added Latency Sweep on Nothing Headphone (1) ===")
    let db = try! AcousticProfileRepository().loadDatabase()
    let preset = db.device(for: .headphone1)!.presets[0]
    let selfExecutable = Bundle.main.executablePath ?? CommandLine.arguments[0]

    for bufSize in bufferSizes {
        let engine = ProcessTapEqEngine(logger: logger, onlyWhenNothingOutput: true)
        engine.setPreferredBufferFrameSize(bufSize)
        engine.updateEq(bands: preset.bands, preampDb: preset.preampDb)

        let state = engine.enableAndWaitForState(timeoutSeconds: 4.0)
        guard case .running(let session) = state else {
            emit("  buf=\(bufSize): FAILED to start (\(state))")
            engine.stopSync(reason: "failed")
            continue
        }

        try? await Task.sleep(nanoseconds: 350_000_000)

        var addedOutDeltasMs: [Double] = []
        var tapInDeltasMs: [Double] = []
        var ringTransitMs: [Double] = []

        for trial in 1...4 {
            engine.armImpulseDetector(threshold: 0.06)

            let pipe = Pipe()
            let child = Process()
            child.executableURL = URL(fileURLWithPath: selfExecutable)
            child.arguments = ["--impulse-emitter"]
            child.standardOutput = pipe
            try? child.run()
            child.waitUntilExit()

            let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            try? await Task.sleep(nanoseconds: 150_000_000)

            let timing = engine.snapshotTimingTelemetry()
            if output.hasPrefix("EMIT_OK"),
               let timing,
               timing.detectedTapInHostNs > 0,
               timing.detectedOutputHostNs > 0
            {
                let parts = Dictionary(uniqueKeysWithValues: output.split(separator: " ").dropFirst().compactMap { kv -> (String, UInt64)? in
                    let pair = kv.split(separator: "=")
                    guard pair.count == 2, let v = UInt64(pair[1]) else { return nil }
                    return (String(pair[0]), v)
                })
                if let emitOut = parts["outNs"], let emitNow = parts["nowNs"] {
                    let emitToTapInMs = Double(Int64(bitPattern: timing.detectedTapInHostNs &- emitOut)) / 1_000_000.0
                    let emitToDirectOutMs = Double(Int64(bitPattern: timing.detectedOutputHostNs &- emitOut)) / 1_000_000.0
                    let tapToDirectOutMs = Double(Int64(bitPattern: timing.detectedOutputHostNs &- timing.detectedTapInHostNs)) / 1_000_000.0
                    let emitNowToOutNowMs = Double(Int64(bitPattern: timing.detectedOutputNowHostNs &- emitNow)) / 1_000_000.0
                    tapInDeltasMs.append(emitToTapInMs)
                    addedOutDeltasMs.append(emitToDirectOutMs)
                    ringTransitMs.append(tapToDirectOutMs)
                    emit(String(
                        format: "  [buf=%u/%u trial %d] TRUE ADDED LATENCY (emitOut->BTOut)=%+.2f ms (emitNow->outNow=%+.2f ms) | tapIn=%+.2f ms | ring+DSP=%.2f ms | fill=%u underruns=%llu overruns=%llu",
                        session.tapBufferFrameSize,
                        session.outputBufferFrameSize,
                        trial,
                        emitToDirectOutMs,
                        emitNowToOutNowMs,
                        emitToTapInMs,
                        tapToDirectOutMs,
                        timing.currentRingFillFrames,
                        timing.ringUnderruns,
                        timing.ringOverruns
                    ))
                }
            } else {
                emit("  [buf=\(session.outputBufferFrameSize) trial \(trial)] missed impulse (emitter=\"\(output)\", tapOff=\(timing?.detectedTapFrameOffset ?? -1), outOff=\(timing?.detectedOutputFrameOffset ?? -1))")
            }
        }

        let tel = engine.processor.snapshotTelemetry()
        let timing = engine.snapshotTimingTelemetry()
        let avgAdded = addedOutDeltasMs.isEmpty ? Double.nan : addedOutDeltasMs.reduce(0, +) / Double(addedOutDeltasMs.count)
        let avgTapIn = tapInDeltasMs.isEmpty ? Double.nan : tapInDeltasMs.reduce(0, +) / Double(tapInDeltasMs.count)
        emit(String(
            format: "=> SUMMARY [%@ buf=%u/%u (%.2f ms/cycle) sr=%.0fHz]: TRUE ADDED LATENCY = %.2f ms (tapIn=%.2f ms) | underruns=%llu overruns=%llu trims=%llu | DSP avg=%.2f µs (max=%.2f µs)",
            session.tapMode,
            session.tapBufferFrameSize,
            session.outputBufferFrameSize,
            session.bufferCycleMs,
            session.sampleRateHz,
            avgAdded,
            avgTapIn,
            timing?.ringUnderruns ?? 0,
            timing?.ringOverruns ?? 0,
            timing?.ringLatencyTrims ?? 0,
            tel.averageCallbackDurationUs,
            tel.maxCallbackDurationUs
        ))

        engine.stopSync(reason: "Next buffer size")
        try? await Task.sleep(nanoseconds: 250_000_000)
    }

    return 0
}

// MARK: - Phase 1A: RFCOMM Proof

@MainActor
func runRfcommTest(switchModes: Bool) async -> Int32 {
    emit("=== NOTHING AUDIO HUB — Phase 1A: IOBluetooth RFCOMM Hardware Proof ===")
    let snapshot = MacBluetoothDiscovery.discoverDevices()
    logger.logDiscovery(allNames: snapshot.allBluetoothDeviceNames, matched: snapshot.supportedDevices)

    emit("Paired Bluetooth devices (\(snapshot.allBluetoothDeviceNames.count)): \(snapshot.allBluetoothDeviceNames.joined(separator: ", "))")
    emit("Matched supported Nothing devices: \(snapshot.supportedDevices.count)")
    for d in snapshot.supportedDevices {
        emit("  - \(d.name) [model=\(d.modelId.rawValue), btConnected=\(d.isConnected)]")
    }

    guard let target = snapshot.supportedDevices.first(where: { $0.modelId == .headphone1 && $0.isConnected })
        ?? snapshot.supportedDevices.first(where: { $0.isConnected })
        ?? snapshot.supportedDevices.first
    else {
        emit("ERROR: No paired Nothing headphone found.")
        return 2
    }

    let transport = NothingRfcommTransport(logger: logger)
    transport.onDiagnosticLog = { msg in emit("  [RFCOMM] \(msg)") }

    emit("\n1. Connecting and verifying handshake to \"\(target.name)\"...")
    let ok = await transport.connect(to: target)
    guard ok else {
        emit("FAIL: RFCOMM handshake did not verify.")
        return 1
    }

    await transport.refreshTelemetry()
    try? await Task.sleep(nanoseconds: 600_000_000)

    let initial = transport.currentState
    emit("Telemetry: fw=\(initial.firmwareVersion), battery=\(initial.battery.formatDetail()), anc=\(initial.noiseControl.rawValue)/\(initial.ancStrength.rawValue), wear=\(initial.inEarDetectionEnabled), lowLatency=\(initial.lowLatencyEnabled), eqSlot=\(initial.onboardEq)")

    if switchModes {
        let origMode = initial.noiseControl
        let origLevel = initial.ancStrength
        for (label, mode, level) in [
            ("ANC High", NoiseControlMode.anc, AncLevel.high),
            ("ANC Mid", .anc, .mid),
            ("ANC Low", .anc, .low),
            ("ANC Adaptive", .anc, .adaptive),
            ("Transparency", .transparency, .high),
            ("Off", .off, .high),
            ("Restore", origMode, origLevel),
        ] {
            let sent = await transport.setNoiseControl(mode: mode, level: level)
            try? await Task.sleep(nanoseconds: 650_000_000)
            _ = await transport.readAncState()
            try? await Task.sleep(nanoseconds: 450_000_000)
            let after = transport.currentState
            let matched = (after.noiseControl == mode) && (mode != .anc || after.ancStrength == level)
            emit("  \(label): sent=\(sent), readback=\(after.noiseControl.rawValue)/\(after.ancStrength.rawValue), verified=\(matched)")
        }
    }

    await transport.disconnect()
    emit("PASS: Phase 1A RFCOMM proof completed.")
    return 0
}

// MARK: - Phase 1B: Full Core Audio Process Tap Proof & Benchmarks

@MainActor
func runAudioInfo() -> Int32 {
    emit("=== Core Audio Hardware Inventory (activeSystemTaps=\(activeSystemTapCount())) ===")
    let defOut = CoreAudioHelpers.defaultOutputDeviceID()
    for devID in CoreAudioHelpers.allAudioDevices() {
        guard let info = CoreAudioHelpers.deviceInfo(for: devID) else { continue }
        let isDef = (devID == defOut) ? " [DEFAULT OUTPUT]" : ""
        let rangeStr = CoreAudioHelpers.bufferFrameSizeRange(deviceID: devID)
            .map { "\(Int($0.lowerBound))...\(Int($0.upperBound))" } ?? "n/a"
        emit(String(
            format: "  id=%u \"%@\"%@ transport=%@ sr=%.0fHz in=%dch out=%dch buf=%u(range=%@) outLat=%u+%u+%u=%.2fms model=%@",
            info.deviceID,
            info.name,
            isDef,
            info.transportDescription,
            info.nominalSampleRate,
            info.inputChannelCount,
            info.outputChannelCount,
            info.outputLatency.bufferFrameSize,
            rangeStr,
            info.outputLatency.deviceLatencyFrames,
            info.outputLatency.safetyOffsetFrames,
            info.outputLatency.streamLatencyFrames,
            info.outputLatency.totalHardwarePathMs,
            info.matchedNothingModel?.rawValue ?? "none"
        ))
    }
    return 0
}

@available(macOS 14.4, *)
@MainActor
func runTapTest(preferredBufferSize: UInt32?, testOutputSwitch: Bool) async -> Int32 {
    emit("=== NOTHING AUDIO HUB — Phase 1B: Low-Latency Dual-IOProc Tap EQ Proof ===")
    _ = runAudioInfo()

    guard let defaultOutID = CoreAudioHelpers.defaultOutputDeviceID(),
          let defaultOutInfo = CoreAudioHelpers.deviceInfo(for: defaultOutID)
    else {
        emit("ERROR: No default Core Audio output device found.")
        return 1
    }

    let db = try! AcousticProfileRepository().loadDatabase()
    let hp1Profile = db.device(for: .headphone1)!
    let preset = hp1Profile.presets[0] // 01 SOUNDGUYS HOUSE
    emit("\n1. Loaded preset: \(preset.displayTitle) (preamp=\(preset.preampDb) dB, \(preset.bands.count) bands)")

    let engine = ProcessTapEqEngine(logger: logger, onlyWhenNothingOutput: true)
    engine.onDiagnosticLog = { emit("  [TAP] \($0)") }
    if let preferredBufferSize { engine.setPreferredBufferFrameSize(preferredBufferSize) }
    engine.updateEq(bands: preset.bands, preampDb: preset.preampDb)

    emit("\n2. Starting low-latency ProcessTapEqEngine on \"\(defaultOutInfo.name)\"...")
    let state = engine.enableAndWaitForState(timeoutSeconds: 4.0)
    guard case .running(let session) = state else {
        emit("FAIL: Engine did not reach .running state (state=\(state)).")
        engine.stopSync(reason: "Test failed")
        return 2
    }

    emit(String(
        format: "  Session: mode=%@, sr=%.0fHz (tap=%.0fHz %uch), tapBuf=%u, outBuf=%u (%.2fms), tapAggInLat=%.2fms, btOutLat=%.2fms, ownExcluded=%@",
        session.tapMode,
        session.sampleRateHz,
        session.tapFormatSampleRateHz,
        session.tapFormatChannels,
        session.tapBufferFrameSize,
        session.outputBufferFrameSize,
        session.bufferCycleMs,
        session.tapAggregateInputLatency.totalHardwarePathMs,
        session.targetOutputLatency.totalHardwarePathMs,
        session.ownProcessExcluded ? "YES" : "NO"
    ))

    // 3. End-to-end 4000 Hz EQ gain accuracy verification via external afplay
    emit("\n3. End-to-end 4000 Hz capture & EQ verification (external afplay at -26 dBFS)...")
    let tempWav = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nothing_phase1_4khz.wav")
    defer { try? FileManager.default.removeItem(at: tempWav) }
    try? writeGentleStereoSineWav(to: tempWav, frequencyHz: 4000.0, durationSeconds: 2.5, sampleRate: Int(session.sampleRateHz), amplitudeDbFs: -26.0)

    engine.processor.resetTelemetry()
    let expected4kGainDb = BiquadCalculator.evaluateCompositeEqDb(bands: preset.bands, frequencyHz: 4000.0, sampleRateHz: session.sampleRateHz) + preset.preampDb
    let afplayProc = spawnAfplay(wavURL: tempWav)
    try? await Task.sleep(nanoseconds: 2_800_000_000)
    afplayProc?.waitUntilExit()

    let tel4k = engine.processor.snapshotTelemetry()
    let measuredGainDb: Double? = (tel4k.inputPeakLinear > 1e-5 && tel4k.outputPeakLinear > 1e-5)
        ? 20.0 * log10(Double(tel4k.outputPeakLinear) / Double(tel4k.inputPeakLinear))
        : nil
    if let measuredGainDb {
        emit(String(
            format: "  4000 Hz Verification: in=%.2f dBFS -> out=%.2f dBFS | measured=%+.2f dB vs analytical=%+.2f dB (diff=%.2f dB) | nonSilent=%llu/%llu",
            20.0 * log10(Double(tel4k.inputPeakLinear)),
            20.0 * log10(Double(tel4k.outputPeakLinear)),
            measuredGainDb,
            expected4kGainDb,
            abs(measuredGainDb - expected4kGainDb),
            tel4k.nonSilentCallbacks,
            tel4k.totalCallbacks
        ))
    }

    // 4. Sustained 10-second streaming benchmark
    emit("\n4. Sustained 10-second active streaming benchmark (CPU, memory, wakeups, ring stability)...")
    let tempWav2 = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("nothing_phase1_10s.wav")
    defer { try? FileManager.default.removeItem(at: tempWav2) }
    try? writeGentleStereoSineWav(to: tempWav2, frequencyHz: 440.0, durationSeconds: 10.0, sampleRate: Int(session.sampleRateHz), amplitudeDbFs: -30.0)

    engine.processor.resetTelemetry()
    let benchStartM = sampleProcessMetrics()
    let benchStartT = DispatchTime.now()
    let benchProc = spawnAfplay(wavURL: tempWav2)

    try? await Task.sleep(nanoseconds: 5_000_000_000)
    let preset2 = hp1Profile.presets[2] // 03 HARMAN (1)
    engine.updateEq(bands: preset2.bands, preampDb: preset2.preampDb)
    try? await Task.sleep(nanoseconds: 5_200_000_000)
    benchProc?.waitUntilExit()

    let benchSec = Double(DispatchTime.now().uptimeNanoseconds - benchStartT.uptimeNanoseconds) / 1_000_000_000.0
    let benchEndM = sampleProcessMetrics()
    let benchTel = engine.processor.snapshotTelemetry()
    let benchRing = engine.snapshotTimingTelemetry()

    let activeCpu = ((benchEndM.totalCpuSeconds - benchStartM.totalCpuSeconds) / max(0.001, benchSec)) * 100.0
    let activeIdleW = Double(benchEndM.idleWakeups - benchStartM.idleWakeups) / max(0.001, benchSec)
    let activeIntW = Double(benchEndM.interruptWakeups - benchStartM.interruptWakeups) / max(0.001, benchSec)

    emit("  Active Streaming Performance (10s window):")
    emit(String(format: "    Process CPU Usage:    %.2f%% (of 1 core)", activeCpu))
    emit(String(format: "    Physical Footprint:   %.2f MB (RSS: %.2f MB)", benchEndM.physicalFootprintMB, benchEndM.residentMB))
    emit(String(format: "    Wakeups/sec:          idle=%.1f/s, interrupt=%.1f/s", activeIdleW, activeIntW))
    emit(String(format: "    DSP Callback Time:    avg=%.2f µs, max=%.2f µs (budget=%.0f µs -> %.3f%% DSP load)",
                benchTel.averageCallbackDurationUs,
                benchTel.maxCallbackDurationUs,
                session.bufferCycleMs * 1000.0,
                (benchTel.averageCallbackDurationUs / max(1.0, session.bufferCycleMs * 1000.0)) * 100.0))
    emit(String(format: "    Ring Stability:       tapCB=%llu (%llu fr, last=%u), outCB=%llu (%llu fr, last=%u), underruns=%llu, overruns=%llu, trims=%llu, maxFill=%u frames",
                benchRing?.tapCallbacks ?? 0,
                benchRing?.tapFramesTotal ?? 0,
                benchRing?.lastTapBufferFrames ?? 0,
                benchRing?.outputCallbacks ?? 0,
                benchRing?.outputFramesTotal ?? 0,
                benchRing?.lastOutputBufferFrames ?? 0,
                benchRing?.ringUnderruns ?? 0,
                benchRing?.ringOverruns ?? 0,
                benchRing?.ringLatencyTrims ?? 0,
                benchRing?.maxRingFillFrames ?? 0))

    // 5. Output device change edge case
    if testOutputSwitch {
        if let speaker = CoreAudioHelpers.allAudioDevices()
            .compactMap({ CoreAudioHelpers.deviceInfo(for: $0) })
            .first(where: { $0.deviceID != defaultOutID && $0.outputChannelCount >= 2 && $0.matchedNothingModel == nil })
        {
            emit("\n5. Testing Output Device Change (Nothing Headphone (1) -> \"\(speaker.name)\" -> Nothing Headphone (1))...")
            _ = setDefaultOutputDevice(speaker.deviceID)
            try? await Task.sleep(nanoseconds: 800_000_000)
            emit("  On \"\(speaker.name)\": engineRunning=\(engine.currentState.isRunning), activeSystemTaps=\(activeSystemTapCount())")
            _ = setDefaultOutputDevice(defaultOutID)
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            emit("  Back on \"\(defaultOutInfo.name)\": engineRunning=\(engine.currentState.isRunning), activeSystemTaps=\(activeSystemTapCount())")
        }
    }

    // 6. Stop engine completely (EQ OFF) and measure 4s idle metrics
    emit("\n6. Stopping EQ engine (EQ OFF) and measuring 4s idle overhead...")
    engine.stopSync(reason: "EQ toggled off")
    try? await Task.sleep(nanoseconds: 400_000_000)

    let idleStartM = sampleProcessMetrics()
    let idleStartT = DispatchTime.now()
    let cbBefore = engine.processor.snapshotTelemetry().totalCallbacks
    try? await Task.sleep(nanoseconds: 4_000_000_000)
    let idleSec = Double(DispatchTime.now().uptimeNanoseconds - idleStartT.uptimeNanoseconds) / 1_000_000_000.0
    let idleEndM = sampleProcessMetrics()
    let cbAfter = engine.processor.snapshotTelemetry().totalCallbacks

    let idleCpu = ((idleEndM.totalCpuSeconds - idleStartM.totalCpuSeconds) / max(0.001, idleSec)) * 100.0
    let idleW = Double(idleEndM.idleWakeups - idleStartM.idleWakeups) / max(0.001, idleSec)

    emit("  Idle (EQ OFF) Metrics (4s window):")
    emit(String(format: "    Process CPU Usage:    %.3f%%", idleCpu))
    emit(String(format: "    Physical Footprint:   %.2f MB (RSS: %.2f MB)", idleEndM.physicalFootprintMB, idleEndM.residentMB))
    emit(String(format: "    Idle Wakeups/sec:     %.2f/s", idleW))
    emit("    Audio Callbacks:      \(cbAfter - cbBefore) (expected: 0), activeSystemTaps=\(activeSystemTapCount())")

    let passed = (tel4k.nonSilentCallbacks > 0) && (cbAfter == cbBefore) && ((benchRing?.ringUnderruns ?? 1) == 0)
    emit(passed ? "\nPASS: Phase 1B low-latency Core Audio Process Tap EQ proof passed with 0 underruns." : "\nDONE: Check metrics above.")
    return passed ? 0 : 5
}

@available(macOS 14.4, *)
@MainActor
func runTapHold(seconds: Double, preferredBufferSize: UInt32?) async -> Int32 {
    emit("=== NOTHING AUDIO HUB — Tap Hold Mode (pid=\(getpid()), duration=\(Int(seconds))s) ===")
    let db = try! AcousticProfileRepository().loadDatabase()
    let preset = db.device(for: .headphone1)!.presets[0]

    let engine = ProcessTapEqEngine(logger: logger, onlyWhenNothingOutput: true)
    engine.onDiagnosticLog = { emit("  [TAP] \($0)") }
    if let preferredBufferSize { engine.setPreferredBufferFrameSize(preferredBufferSize) }
    engine.updateEq(bands: preset.bands, preampDb: preset.preampDb)

    let state = engine.enableAndWaitForState(timeoutSeconds: 4.0)
    guard case .running(let session) = state else {
        emit("HOLD_FAILED: \(state)")
        return 1
    }
    emit("HOLD_READY pid=\(getpid()) sr=\(Int(session.sampleRateHz)) tapBuf=\(session.tapBufferFrameSize) outBuf=\(session.outputBufferFrameSize) systemTaps=\(activeSystemTapCount())")
    try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
    engine.stopSync(reason: "Hold completed")
    emit("HOLD_DONE systemTaps=\(activeSystemTapCount())")
    return 0
}

// MARK: - Interactive Listening Mode (--listen)

@available(macOS 14.4, *)
@MainActor
final class InteractiveListenController {
    private let engine: ProcessTapEqEngine
    private let presets: [EqPreset]
    private let logger: DiagnosticLogger
    private let intervalSeconds: Double
    private let startTime = DispatchTime.now()

    private var eqEnabled = true
    private var currentPresetIndex: Int
    private var currentBufferSize: UInt32
    private var lastMetrics = sampleProcessMetrics()
    private var lastTickTime = DispatchTime.now()
    private var lastUnderruns: UInt64 = 0
    private var lastOverruns: UInt64 = 0
    private var lastTrims: UInt64 = 0

    private var telemetryTimer: DispatchSourceTimer?
    private var stdinSource: DispatchSourceRead?
    private var sigIntSource: DispatchSourceSignal?
    private var sigTermSource: DispatchSourceSignal?
    private var originalTermios: termios?
    private var isShuttingDown = false

    private static let timeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    init(
        presets: [EqPreset],
        initialPresetIndex: Int,
        initialBufferSize: UInt32,
        intervalSeconds: Double,
        logger: DiagnosticLogger
    ) {
        self.presets = presets
        self.currentPresetIndex = max(0, min(presets.count - 1, initialPresetIndex))
        self.currentBufferSize = initialBufferSize
        self.intervalSeconds = max(1.0, intervalSeconds)
        self.logger = logger
        self.engine = ProcessTapEqEngine(logger: logger, onlyWhenNothingOutput: true)
    }

    func start() {
        setupTerminalRawModeIfTTY()
        installSignalHandlers()

        engine.onDiagnosticLog = { [weak self] msg in
            self?.printEvent("[ENGINE] \(msg)")
        }
        engine.onStateChanged = { [weak self] st in
            self?.handleStateChanged(st)
        }

        let preset = presets[currentPresetIndex]
        engine.setPreferredBufferFrameSize(currentBufferSize)
        engine.updateEq(bands: preset.bands, preampDb: preset.preampDb)

        printBanner()
        engine.setEnabled(true)

        startPeriodicTelemetryTimer()
        startKeyboardListener()
    }

    private func printBanner() {
        emit("==========================================================================")
        emit(" NOTHING AUDIO HUB (macOS) — Phase 1 Interactive Listening Mode")
        emit(" Brand: MRSOLDZ.STUDIO (unofficial community app)")
        emit("==========================================================================")
        emit(" Presets for Nothing Headphone (1):")
        for (idx, p) in presets.enumerated() {
            let marker = (idx == currentPresetIndex) ? "*" : " "
            emit(String(format: "  %@[%d] %@  (preamp %.1f dB) — %@", marker, idx + 1, p.displayTitle, p.preampDb, p.acousticDescription))
        }
        emit("")
        emit(" Controls (single key, no Enter needed):")
        emit("   [e] or [Space]  Toggle EQ ON / OFF (completely stops tap when OFF)")
        emit("   [1]..[5]        Select preset 01..05 live")
        emit("   [n] / [p]       Next / Previous preset")
        emit("   [b]             Toggle buffer size 256 (+12.9 ms) <-> 512 (+27.2 ms)")
        emit("   [s]             Print telemetry & status snapshot now")
        emit("   [h]             Show controls")
        emit("   [q] or Ctrl+C   Stop EQ cleanly and quit")
        emit("")
        emit(String(format: " Telemetry logs every %.0fs here and to ~/Library/Logs/NothingAudioHub/log.txt", intervalSeconds))
        emit("==========================================================================")
    }

    private func printHelp() {
        emit("Controls: [e/Space]=Toggle EQ  [1-5]=Preset  [n/p]=Next/Prev  [b]=Buf 256/512  [s]=Status  [q]=Quit")
    }

    private func handleStateChanged(_ state: TapEngineState) {
        switch state {
        case .starting:
            printEvent("[STATE] Starting process tap EQ...")
        case .running(let s):
            printEvent(String(
                format: "[STATE] RUNNING on \"%@\" (%@, %.0f Hz, tapBuf=%u, outBuf=%u [%.2f ms], mode=%@) | Preset: %@",
                s.targetDeviceName,
                s.targetDeviceTransport,
                s.sampleRateHz,
                s.tapBufferFrameSize,
                s.outputBufferFrameSize,
                s.bufferCycleMs,
                s.tapMode,
                presets[currentPresetIndex].displayTitle
            ))
        case .stopped(let reason):
            printEvent("[STATE] STOPPED (\(reason))")
        case .permissionDenied(let detail):
            printEvent("[PERMISSION DENIED] \(detail)")
            printEvent("  -> Open System Settings > Privacy & Security > Screen & System Audio Recording > System Audio Recording Only, enable Terminal, then press [e] twice to restart.")
        case .error(let code, let detail):
            printEvent("[STATE] ERROR (\(CoreAudioHelpers.formatOSStatus(code))): \(detail)")
        }
    }

    private func startPeriodicTelemetryTimer() {
        let timer = DispatchSource.makeTimerSource(queue: .main)
        timer.schedule(deadline: .now() + intervalSeconds, repeating: intervalSeconds)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.logTelemetrySnapshot(tag: "\(Int(self.intervalSeconds))S")
        }
        telemetryTimer = timer
        timer.resume()
    }

    private func logTelemetrySnapshot(tag: String) {
        let now = DispatchTime.now()
        let elapsedSec = Double(now.uptimeNanoseconds - startTime.uptimeNanoseconds) / 1_000_000_000.0
        let tickSec = max(0.001, Double(now.uptimeNanoseconds - lastTickTime.uptimeNanoseconds) / 1_000_000_000.0)
        let curMetrics = sampleProcessMetrics()
        let cpuPct = ((curMetrics.totalCpuSeconds - lastMetrics.totalCpuSeconds) / tickSec) * 100.0

        lastTickTime = now
        lastMetrics = curMetrics

        let preset = presets[currentPresetIndex]
        let st = engine.currentState
        let dsp = engine.processor.snapshotTelemetry()
        let ring = engine.snapshotTimingTelemetry()

        let uTotal = ring?.ringUnderruns ?? 0
        let oTotal = ring?.ringOverruns ?? 0
        let tTotal = ring?.ringLatencyTrims ?? 0
        let uDelta = uTotal >= lastUnderruns ? (uTotal - lastUnderruns) : uTotal
        let oDelta = oTotal >= lastOverruns ? (oTotal - lastOverruns) : oTotal
        let tDelta = tTotal >= lastTrims ? (tTotal - lastTrims) : tTotal
        lastUnderruns = uTotal
        lastOverruns = oTotal
        lastTrims = tTotal

        let stateLabel: String
        let audioDetail: String
        switch st {
        case .running(let s):
            stateLabel = "RUNNING"
            audioDetail = String(format: "%.0fHz buf=%u/%u", s.sampleRateHz, s.tapBufferFrameSize, s.outputBufferFrameSize)
        case .starting:
            stateLabel = "STARTING"
            audioDetail = "initializing"
        case .stopped(let reason):
            stateLabel = eqEnabled ? "PAUSED" : "OFF"
            audioDetail = reason
        case .permissionDenied:
            stateLabel = "PERM_DENIED"
            audioDetail = "grant System Audio Recording"
        case .error(let code, _):
            stateLabel = "ERROR"
            audioDetail = CoreAudioHelpers.formatOSStatus(code)
        }

        let inPeakDb = dsp.inputPeakLinear > 1e-6 ? 20.0 * log10(Double(dsp.inputPeakLinear)) : -120.0
        let outPeakDb = dsp.outputPeakLinear > 1e-6 ? 20.0 * log10(Double(dsp.outputPeakLinear)) : -120.0
        let mins = Int(elapsedSec) / 60
        let secs = Int(elapsedSec) % 60

        let line = String(
            format: "[%@] [+%02d:%02d] EQ=%@ state=%@ (%@) | preset=\"%@\" | underruns=%llu (+%llu) overruns=%llu (+%llu) trims=%llu (+%llu) ringFill=%u (max=%u) | dsp=%.1f/%.1fµs peak=%.1f->%.1fdBFS | cpu=%.2f%% mem=%.1fMB",
            tag,
            mins,
            secs,
            eqEnabled ? "ON" : "OFF",
            stateLabel,
            audioDetail,
            preset.displayTitle,
            uTotal, uDelta,
            oTotal, oDelta,
            tTotal, tDelta,
            ring?.currentRingFillFrames ?? 0,
            ring?.maxRingFillFrames ?? 0,
            dsp.averageCallbackDurationUs,
            dsp.maxCallbackDurationUs,
            inPeakDb,
            outPeakDb,
            cpuPct,
            curMetrics.physicalFootprintMB
        )

        printEvent(line)
        logger.logInfo("LISTEN", line)
    }

    private func startKeyboardListener() {
        let src = DispatchSource.makeReadSource(fileDescriptor: STDIN_FILENO, queue: .main)
        src.setEventHandler { [weak self] in
            guard let self else { return }
            var buf = [UInt8](repeating: 0, count: 16)
            let n = read(STDIN_FILENO, &buf, buf.count)
            if n <= 0 {
                // EOF on piped stdin -> shut down cleanly
                self.shutdown(reason: "stdin EOF")
                return
            }
            for i in 0..<n {
                self.handleKeyByte(buf[i])
            }
        }
        stdinSource = src
        src.resume()
    }

    private func handleKeyByte(_ byte: UInt8) {
        switch byte {
        case 0x03, UInt8(ascii: "q"), UInt8(ascii: "Q"):
            shutdown(reason: "User pressed quit")
        case UInt8(ascii: "e"), UInt8(ascii: "E"), UInt8(ascii: " "):
            toggleEq()
        case UInt8(ascii: "1")...UInt8(ascii: "5"):
            let idx = Int(byte - UInt8(ascii: "1"))
            selectPreset(index: idx)
        case UInt8(ascii: "n"), UInt8(ascii: "N"), UInt8(ascii: "]"):
            selectPreset(index: (currentPresetIndex + 1) % presets.count)
        case UInt8(ascii: "p"), UInt8(ascii: "P"), UInt8(ascii: "["):
            selectPreset(index: (currentPresetIndex - 1 + presets.count) % presets.count)
        case UInt8(ascii: "b"), UInt8(ascii: "B"):
            toggleBufferSize()
        case UInt8(ascii: "s"), UInt8(ascii: "S"):
            logTelemetrySnapshot(tag: "STATUS")
        case UInt8(ascii: "h"), UInt8(ascii: "H"), UInt8(ascii: "?"):
            printHelp()
        default:
            break
        }
    }

    private func toggleEq() {
        eqEnabled.toggle()
        if eqEnabled {
            let p = presets[currentPresetIndex]
            engine.updateEq(bands: p.bands, preampDb: p.preampDb)
            printEvent("[KEY] EQ -> ON (preset: \(p.displayTitle), buf=\(currentBufferSize))")
            engine.setEnabled(true)
        } else {
            printEvent("[KEY] EQ -> OFF (stopping process tap engine completely)")
            engine.setEnabled(false)
        }
    }

    private func selectPreset(index: Int) {
        guard index >= 0 && index < presets.count else { return }
        currentPresetIndex = index
        let p = presets[currentPresetIndex]
        engine.updateEq(bands: p.bands, preampDb: p.preampDb)
        printEvent(String(format: "[KEY] Preset -> %@ (preamp %.1f dB) — %@", p.displayTitle, p.preampDb, p.acousticDescription))
    }

    private func toggleBufferSize() {
        currentBufferSize = (currentBufferSize == 256) ? 512 : 256
        let estMs = currentBufferSize == 256 ? "~12.9 ms" : "~27.2 ms"
        printEvent("[KEY] Buffer size -> \(currentBufferSize) frames (\(estMs) est. added latency)")
        engine.setPreferredBufferFrameSize(currentBufferSize)
    }

    private func installSignalHandlers() {
        signal(SIGINT, SIG_IGN)
        signal(SIGTERM, SIG_IGN)

        let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intSrc.setEventHandler { [weak self] in
            self?.shutdown(reason: "SIGINT (Ctrl+C)")
        }
        sigIntSource = intSrc
        intSrc.resume()

        let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        termSrc.setEventHandler { [weak self] in
            self?.shutdown(reason: "SIGTERM")
        }
        sigTermSource = termSrc
        termSrc.resume()
    }

    private func setupTerminalRawModeIfTTY() {
        guard isatty(STDIN_FILENO) != 0 else { return }
        var orig = termios()
        guard tcgetattr(STDIN_FILENO, &orig) == 0 else { return }
        originalTermios = orig
        var raw = orig
        raw.c_lflag &= ~UInt(ICANON | ECHO)
        withUnsafeMutablePointer(to: &raw.c_cc) { ptr in
            ptr.withMemoryRebound(to: cc_t.self, capacity: Int(NCCS)) { cc in
                cc[Int(VMIN)] = 1
                cc[Int(VTIME)] = 0
            }
        }
        _ = tcsetattr(STDIN_FILENO, TCSANOW, &raw)
    }

    private func restoreTerminalMode() {
        if var orig = originalTermios {
            _ = tcsetattr(STDIN_FILENO, TCSANOW, &orig)
            originalTermios = nil
        }
    }

    private func shutdown(reason: String) {
        guard !isShuttingDown else { return }
        isShuttingDown = true

        telemetryTimer?.cancel()
        telemetryTimer = nil
        stdinSource?.cancel()
        stdinSource = nil
        sigIntSource?.cancel()
        sigIntSource = nil
        sigTermSource?.cancel()
        sigTermSource = nil

        logTelemetrySnapshot(tag: "FINAL")
        printEvent("[EXIT] Stopping EQ engine (\(reason))...")
        engine.stopSync(reason: reason)
        restoreTerminalMode()
        printEvent("[EXIT] Clean shutdown complete. System audio restored.")
        try? outFileHandle?.close()
        CFRunLoopStop(CFRunLoopGetMain())
    }

    private func printEvent(_ message: String) {
        let ts = Self.timeFormatter.string(from: Date())
        emit("\(ts) \(message)")
    }
}

private var retainedListenController: AnyObject?

// MARK: - Entrypoint

setbuf(stdout, nil)
setbuf(stderr, nil)

if command == "--impulse-emitter" {
    exit(runImpulseEmitter())
}

_ = NSApplication.shared

var exitCode: Int32 = 0
Task { @MainActor in
    let preferredBuf: UInt32? = {
        if let idx = args.firstIndex(of: "--buf"), idx + 1 < args.count {
            return UInt32(args[idx + 1])
        }
        return nil
    }()

    switch command {
    case "--rfcomm-test":
        exitCode = await runRfcommTest(switchModes: !args.contains("--read-only"))
    case "--audio-info":
        exitCode = runAudioInfo()
    case "--tap-test":
        if #available(macOS 14.4, *) {
            exitCode = await runTapTest(preferredBufferSize: preferredBuf, testOutputSwitch: !args.contains("--no-output-switch"))
        } else {
            emit("ERROR: Core Audio Process Tap requires macOS 14.4 or newer.")
            exitCode = 1
        }
    case "--latency-test":
        if #available(macOS 14.4, *) {
            exitCode = await runLatencySweep(bufferSizes: [512, 256, 128])
        } else {
            emit("ERROR: Core Audio Process Tap requires macOS 14.4 or newer.")
            exitCode = 1
        }
    case "--listen":
        if #available(macOS 14.4, *) {
            do {
                let db = try AcousticProfileRepository().loadDatabase()
                guard let hp1 = db.device(for: .headphone1) else {
                    emit("ERROR: Nothing Headphone (1) profile missing from acoustic_profiles.json.")
                    exitCode = 1
                    CFRunLoopStop(CFRunLoopGetMain())
                    return
                }
                let presetArg = args.firstIndex(of: "--preset").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 1
                let intervalArg = args.firstIndex(of: "--interval").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 30.0
                let controller = InteractiveListenController(
                    presets: hp1.presets,
                    initialPresetIndex: max(0, presetArg - 1),
                    initialBufferSize: preferredBuf ?? 256,
                    intervalSeconds: intervalArg,
                    logger: logger
                )
                retainedListenController = controller
                controller.start()
                // Stay in CFRunLoopRun() until user presses 'q' or Ctrl+C
                return
            } catch {
                emit("ERROR: Failed to load presets: \(error)")
                exitCode = 1
            }
        } else {
            emit("ERROR: Core Audio Process Tap requires macOS 14.4 or newer.")
            exitCode = 1
        }
    case "--tap-hold":
        if #available(macOS 14.4, *) {
            let secs = args.firstIndex(of: "--seconds").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 15.0
            exitCode = await runTapHold(seconds: secs, preferredBufferSize: preferredBuf)
        } else {
            emit("ERROR: Core Audio Process Tap requires macOS 14.4 or newer.")
            exitCode = 1
        }
    default:
        emit("Usage: Phase1Harness [--listen [--preset 1-5] [--buf 256|512] [--interval 30] | --rfcomm-test | --audio-info | --tap-test | --latency-test | --tap-hold --seconds N] [--out <path>]")
        exitCode = 1
    }
    try? outFileHandle?.close()
    CFRunLoopStop(CFRunLoopGetMain())
}

CFRunLoopRun()
exit(exitCode)
