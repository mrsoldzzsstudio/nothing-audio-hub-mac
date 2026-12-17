import AudioToolbox
import CoreAudio
import Foundation
import NothingAudioHubCore

public struct CoreAudioLatencyMetrics: Equatable, Sendable {
    public let deviceLatencyFrames: UInt32
    public let safetyOffsetFrames: UInt32
    public let streamLatencyFrames: UInt32
    public let bufferFrameSize: UInt32
    public let sampleRateHz: Double

    public init(
        deviceLatencyFrames: UInt32,
        safetyOffsetFrames: UInt32,
        streamLatencyFrames: UInt32,
        bufferFrameSize: UInt32,
        sampleRateHz: Double
    ) {
        self.deviceLatencyFrames = deviceLatencyFrames
        self.safetyOffsetFrames = safetyOffsetFrames
        self.streamLatencyFrames = streamLatencyFrames
        self.bufferFrameSize = bufferFrameSize
        self.sampleRateHz = sampleRateHz
    }

    public var totalHardwarePathFrames: UInt32 {
        deviceLatencyFrames + safetyOffsetFrames + streamLatencyFrames
    }

    public var totalHardwarePathMs: Double {
        guard sampleRateHz > 0 else { return 0 }
        return Double(totalHardwarePathFrames) * 1000.0 / sampleRateHz
    }

    public var bufferCycleMs: Double {
        guard sampleRateHz > 0 else { return 0 }
        return Double(bufferFrameSize) * 1000.0 / sampleRateHz
    }
}

public struct CoreAudioDeviceInfo: Equatable, Sendable {
    public let deviceID: AudioObjectID
    public let uid: String
    public let name: String
    public let transportType: UInt32
    public let nominalSampleRate: Double
    public let inputChannelCount: Int
    public let outputChannelCount: Int
    public let inputBufferChannels: [UInt32]
    public let outputBufferChannels: [UInt32]
    public let outputLatency: CoreAudioLatencyMetrics
    public let isAlive: Bool
    public let matchedNothingModel: DeviceModelId?

    public var isBluetooth: Bool {
        transportType == kAudioDeviceTransportTypeBluetooth
            || transportType == kAudioDeviceTransportTypeBluetoothLE
    }

    public var isUsb: Bool {
        transportType == kAudioDeviceTransportTypeUSB
    }

    public var transportDescription: String {
        switch transportType {
        case kAudioDeviceTransportTypeBluetooth: return "Bluetooth"
        case kAudioDeviceTransportTypeBluetoothLE: return "Bluetooth LE"
        case kAudioDeviceTransportTypeUSB: return "USB"
        case kAudioDeviceTransportTypeBuiltIn: return "Built-In"
        case kAudioDeviceTransportTypeAggregate: return "Aggregate"
        case kAudioDeviceTransportTypeVirtual: return "Virtual"
        default: return String(format: "0x%08X", transportType)
        }
    }
}

public enum CoreAudioHelpers {
    public static func defaultOutputDeviceID() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &deviceID
        )
        guard status == noErr, deviceID != kAudioObjectUnknown else { return nil }
        return deviceID
    }

    public static func allAudioDevices() -> [AudioObjectID] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDevices,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr,
              size > 0
        else {
            return []
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var devices = [AudioObjectID](repeating: kAudioObjectUnknown, count: count)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            0,
            nil,
            &size,
            &devices
        )
        return status == noErr ? devices : []
    }

    public static func stringProperty(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return nil }
        var cfStr: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &cfStr)
        guard status == noErr, let unwrapped = cfStr?.takeRetainedValue() else { return nil }
        return unwrapped as String
    }

    public static func uint32Property(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> UInt32? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return nil }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    public static func float64Property(
        objectID: AudioObjectID,
        selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal
    ) -> Double? {
        var address = AudioObjectPropertyAddress(
            mSelector: selector,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(objectID, &address) else { return nil }
        var value: Float64 = 0
        var size = UInt32(MemoryLayout<Float64>.size)
        let status = AudioObjectGetPropertyData(objectID, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    public static func setBufferFrameSize(deviceID: AudioObjectID, frames: UInt32) -> OSStatus {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSize,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var mutable = frames
        return AudioObjectSetPropertyData(
            deviceID,
            &address,
            0,
            nil,
            UInt32(MemoryLayout<UInt32>.size),
            &mutable
        )
    }

    public static func bufferFrameSizeRange(deviceID: AudioObjectID) -> ClosedRange<Double>? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyBufferFrameSizeRange,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &address) else { return nil }
        var range = AudioValueRange(mMinimum: 0, mMaximum: 0)
        var size = UInt32(MemoryLayout<AudioValueRange>.size)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &range) == noErr,
              range.mMaximum >= range.mMinimum
        else { return nil }
        return range.mMinimum...range.mMaximum
    }

    public static func streamConfigurationBuffers(
        deviceID: AudioObjectID,
        scope: AudioObjectPropertyScope
    ) -> [UInt32] {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreamConfiguration,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioBufferList>.size)
        else {
            return []
        }

        let rawPtr = UnsafeMutableRawPointer.allocate(
            byteCount: Int(size),
            alignment: MemoryLayout<AudioBufferList>.alignment
        )
        defer { rawPtr.deallocate() }

        let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, rawPtr)
        guard status == noErr else { return [] }

        let ablPtr = rawPtr.assumingMemoryBound(to: AudioBufferList.self)
        let buffers = UnsafeMutableAudioBufferListPointer(ablPtr)
        return buffers.map { $0.mNumberChannels }
    }

    public static func firstStreamLatencyFrames(
        deviceID: AudioObjectID,
        scope: AudioObjectPropertyScope
    ) -> UInt32 {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyStreams,
            mScope: scope,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioStreamID>.size)
        else {
            return 0
        }
        let count = Int(size) / MemoryLayout<AudioStreamID>.size
        var streams = [AudioStreamID](repeating: kAudioObjectUnknown, count: count)
        guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &streams) == noErr,
              let firstStream = streams.first,
              firstStream != kAudioObjectUnknown
        else {
            return 0
        }
        return uint32Property(objectID: firstStream, selector: kAudioStreamPropertyLatency) ?? 0
    }

    public static func latencyMetrics(
        deviceID: AudioObjectID,
        scope: AudioObjectPropertyScope
    ) -> CoreAudioLatencyMetrics {
        let sr = float64Property(objectID: deviceID, selector: kAudioDevicePropertyNominalSampleRate) ?? 48000.0
        let devLat = uint32Property(objectID: deviceID, selector: kAudioDevicePropertyLatency, scope: scope) ?? 0
        let safety = uint32Property(objectID: deviceID, selector: kAudioDevicePropertySafetyOffset, scope: scope) ?? 0
        let streamLat = firstStreamLatencyFrames(deviceID: deviceID, scope: scope)
        let bufSize = uint32Property(objectID: deviceID, selector: kAudioDevicePropertyBufferFrameSize) ?? 0
        return CoreAudioLatencyMetrics(
            deviceLatencyFrames: devLat,
            safetyOffsetFrames: safety,
            streamLatencyFrames: streamLat,
            bufferFrameSize: bufSize,
            sampleRateHz: sr
        )
    }

    public static func deviceInfo(for deviceID: AudioObjectID) -> CoreAudioDeviceInfo? {
        guard deviceID != kAudioObjectUnknown else { return nil }
        guard let uid = stringProperty(objectID: deviceID, selector: kAudioDevicePropertyDeviceUID),
              let name = stringProperty(objectID: deviceID, selector: kAudioDevicePropertyDeviceNameCFString)
        else {
            return nil
        }

        let transport = uint32Property(objectID: deviceID, selector: kAudioDevicePropertyTransportType) ?? 0
        let sr = float64Property(objectID: deviceID, selector: kAudioDevicePropertyNominalSampleRate) ?? 48000.0
        let inBufs = streamConfigurationBuffers(deviceID: deviceID, scope: kAudioDevicePropertyScopeInput)
        let outBufs = streamConfigurationBuffers(deviceID: deviceID, scope: kAudioDevicePropertyScopeOutput)
        let inCh = inBufs.reduce(0) { $0 + Int($1) }
        let outCh = outBufs.reduce(0) { $0 + Int($1) }
        let isAlive = (uint32Property(objectID: deviceID, selector: kAudioDevicePropertyDeviceIsAlive) ?? 1) != 0
        let outLat = latencyMetrics(deviceID: deviceID, scope: kAudioDevicePropertyScopeOutput)

        return CoreAudioDeviceInfo(
            deviceID: deviceID,
            uid: uid,
            name: name,
            transportType: transport,
            nominalSampleRate: sr,
            inputChannelCount: inCh,
            outputChannelCount: outCh,
            inputBufferChannels: inBufs,
            outputBufferChannels: outBufs,
            outputLatency: outLat,
            isAlive: isAlive,
            matchedNothingModel: ConnectionGuard.matchSupportedModel(name)
        )
    }

    public static func translatePIDToProcessObjectID(_ pid: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var pidValue = pid
        var processObjectID = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &address,
            UInt32(MemoryLayout<pid_t>.size),
            &pidValue,
            &size,
            &processObjectID
        )
        guard status == noErr, processObjectID != kAudioObjectUnknown else {
            return nil
        }
        return processObjectID
    }

    public static func tapUID(for tapID: AudioObjectID) -> String? {
        stringProperty(objectID: tapID, selector: kAudioTapPropertyUID)
    }

    public static func tapFormat(for tapID: AudioObjectID) -> AudioStreamBasicDescription? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioTapPropertyFormat,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var asbd = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        let status = AudioObjectGetPropertyData(tapID, &address, 0, nil, &size, &asbd)
        return status == noErr ? asbd : nil
    }

    /// Counts how many OTHER processes on the system are currently running audio output.
    /// Used by the silent-tap permission watchdog to distinguish idle silence from TCC denial.
    public static func otherOutputtingProcessCount(excludingPID myPID: pid_t) -> Int {
        var listAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &listAddr, 0, nil, &size) == noErr,
              size > 0
        else {
            return 0
        }

        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var processIDs = [AudioObjectID](repeating: kAudioObjectUnknown, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &listAddr, 0, nil, &size, &processIDs) == noErr else {
            return 0
        }

        var activeOthers = 0
        for procObj in processIDs where procObj != kAudioObjectUnknown {
            var pidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var pidVal: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            if AudioObjectGetPropertyData(procObj, &pidAddr, 0, nil, &pidSize, &pidVal) == noErr, pidVal == myPID {
                continue
            }

            if let isRunningOut = uint32Property(objectID: procObj, selector: kAudioProcessPropertyIsRunningOutput),
               isRunningOut != 0
            {
                activeOthers += 1
            }
        }
        return activeOthers
    }

    public static func formatOSStatus(_ status: OSStatus) -> String {
        let u = UInt32(bitPattern: status)
        let c1 = (u >> 24) & 0xFF
        let c2 = (u >> 16) & 0xFF
        let c3 = (u >> 8) & 0xFF
        let c4 = u & 0xFF
        let chars = [c1, c2, c3, c4]
        if chars.allSatisfy({ $0 >= 32 && $0 <= 126 }) {
            let fourCC = String(chars.map { Character(UnicodeScalar($0)!) })
            return "\(status) ('\(fourCC)')"
        }
        return "\(status) (0x\(String(format: "%08X", u)))"
    }
}
