import Foundation

public struct NothingFrame: Equatable, Sendable {
    public let headerType: UInt8
    public let commandId: UInt16
    public let operationId: UInt8
    public let payload: [UInt8]
    public let isPushNotification: Bool
    public let rawBytes: [UInt8]

    public init(
        headerType: UInt8,
        commandId: UInt16,
        operationId: UInt8,
        payload: [UInt8],
        isPushNotification: Bool,
        rawBytes: [UInt8] = []
    ) {
        self.headerType = headerType
        self.commandId = commandId
        self.operationId = operationId
        self.payload = payload
        self.isPushNotification = isPushNotification
        self.rawBytes = rawBytes
    }
}

/// Clean-room Swift port of the community-documented Nothing RFCOMM binary framing protocol
/// (header 55 60 01 / push 55 00 01, little-endian command & length, op byte, payload, CRC-16/MODBUS).
public enum NothingProtocol {
    public static let nothingSppServiceUuidString = "aeac4a03-dff5-498f-843a-34487cf133eb"
    public static let nothingSppServiceUuidBytes: [UInt8] = [
        0xAE, 0xAC, 0x4A, 0x03, 0xDF, 0xF5, 0x49, 0x8F,
        0x84, 0x3A, 0x34, 0x48, 0x7C, 0xF1, 0x33, 0xEB,
    ]
    public static let fastPairServiceUuidString = "df21fe2c-2515-4fdb-8886-f12c4d67927c"
    public static let fallbackRfcommChannel: UInt8 = 15

    public static let magicByte: UInt8 = 0x55
    public static let headerTypeStandard: UInt8 = 0x60
    public static let headerTypePush: UInt8 = 0x00
    public static let protocolVersion: UInt8 = 0x01
    public static let headerLength: Int = 8
    public static let crcLength: Int = 2
    public static let minFrameLength: Int = headerLength + crcLength

    // Request command IDs (little-endian wire values)
    public static let cmdReadDeviceInfo: UInt16 = 0xC006
    public static let cmdReadBattery: UInt16 = 0xC007
    public static let cmdReadInEar: UInt16 = 0xC00E
    public static let cmdReadAnc: UInt16 = 0xC01E
    public static let cmdReadEqSlot: UInt16 = 0xC01F
    public static let cmdReadLowLatency: UInt16 = 0xC041
    public static let cmdReadFirmware: UInt16 = 0xC042
    public static let cmdReadFlatEqSwitch: UInt16 = 0xC060

    // Write / Set command IDs (little-endian wire values)
    public static let cmdSetInEar: UInt16 = 0xF004
    public static let cmdSetAnc: UInt16 = 0xF00F
    public static let cmdSetEqSlot: UInt16 = 0xF01F
    public static let cmdSetLowLatency: UInt16 = 0xF040

    // Reply command IDs (device -> host)
    public static let replyDeviceInfo: UInt16 = 0x4006
    public static let replyBattery: UInt16 = 0x4007
    public static let replyInEar: UInt16 = 0x400E
    public static let replyAnc: UInt16 = 0x401E
    public static let replyEqSlot: UInt16 = 0x401F
    public static let replyLowLatency: UInt16 = 0x4041
    public static let replyFirmware: UInt16 = 0x4042
    public static let replyFlatEqSwitch: UInt16 = 0x4060

    // Write ACK command IDs (device -> host)
    public static let ackSetInEar: UInt16 = 0x7004
    public static let ackSetAnc: UInt16 = 0x700F
    public static let ackSetEqSlot: UInt16 = 0x701F
    public static let ackSetLowLatency: UInt16 = 0x7040

    // Unsolicited push notification command IDs (device -> host, header 55 00 01)
    public static let pushAnc: UInt16 = 0xE003
    public static let pushBattery: UInt16 = 0xE007
    public static let pushFlatEqSwitch: UInt16 = 0xE060

    // ANC wire mode bytes
    public static let ancWireHigh: UInt8 = 0x01
    public static let ancWireMid: UInt8 = 0x02
    public static let ancWireLow: UInt8 = 0x03
    public static let ancWireAdaptive: UInt8 = 0x04
    public static let ancWireOff: UInt8 = 0x05
    public static let ancWireTransparency: UInt8 = 0x07

    /// Computes CRC-16/MODBUS (init 0xFFFF, reflected polynomial 0xA001).
    public static func computeCrc16Modbus(_ data: ArraySlice<UInt8>) -> UInt16 {
        var crc: UInt16 = 0xFFFF
        for byte in data {
            crc ^= UInt16(byte)
            for _ in 0..<8 {
                if (crc & 0x0001) != 0 {
                    crc = (crc >> 1) ^ 0xA001
                } else {
                    crc >>= 1
                }
            }
        }
        return crc
    }

    public static func computeCrc16Modbus(_ data: [UInt8]) -> UInt16 {
        computeCrc16Modbus(data[...])
    }

    /// Encodes a command frame: [55, type, 01, cmdLo, cmdHi, lenLo, lenHi, op, ...payload, crcLo, crcHi].
    public static func encodeFrame(
        commandId: UInt16,
        payload: [UInt8] = [],
        operationId: UInt8 = 0x01,
        isPush: Bool = false
    ) -> [UInt8] {
        let totalLength = headerLength + payload.count + crcLength
        var frame = [UInt8](repeating: 0, count: totalLength)

        frame[0] = magicByte
        frame[1] = isPush ? headerTypePush : headerTypeStandard
        frame[2] = protocolVersion
        frame[3] = UInt8(commandId & 0xFF)
        frame[4] = UInt8((commandId >> 8) & 0xFF)
        frame[5] = UInt8(payload.count & 0xFF)
        frame[6] = UInt8((payload.count >> 8) & 0xFF)
        frame[7] = operationId

        if !payload.isEmpty {
            for i in 0..<payload.count {
                frame[headerLength + i] = payload[i]
            }
        }

        let crc = computeCrc16Modbus(frame[0..<(headerLength + payload.count)])
        frame[headerLength + payload.count] = UInt8(crc & 0xFF)
        frame[headerLength + payload.count + 1] = UInt8((crc >> 8) & 0xFF)

        return frame
    }

    /// Validates and decodes a single complete Nothing wire frame.
    /// Returns `(frame, bytesConsumed)` where `frame` is non-nil only when a complete valid frame is decoded.
    public static func tryDecodeFrame(_ buffer: ArraySlice<UInt8>) -> (frame: NothingFrame?, bytesConsumed: Int) {
        let count = buffer.count
        guard count >= minFrameLength else {
            return (nil, 0)
        }

        let base = buffer.startIndex
        guard let magicIdx = buffer.firstIndex(of: magicByte) else {
            return (nil, count)
        }

        let startOffset = magicIdx - base
        if startOffset > 0 {
            return (nil, startOffset)
        }

        let headerType = buffer[base + 1]
        let version = buffer[base + 2]
        if (headerType != headerTypeStandard && headerType != headerTypePush) || version != protocolVersion {
            return (nil, 1)
        }

        let commandId = UInt16(buffer[base + 3]) | (UInt16(buffer[base + 4]) << 8)
        let payloadLen = Int(buffer[base + 5]) | (Int(buffer[base + 6]) << 8)
        if payloadLen > 1024 {
            return (nil, 1)
        }

        let fullFrameLen = headerLength + payloadLen + crcLength
        if count < fullFrameLen {
            return (nil, 0)
        }

        let crcOffset = base + headerLength + payloadLen
        let expectedCrc = UInt16(buffer[crcOffset]) | (UInt16(buffer[crcOffset + 1]) << 8)
        let actualCrc = computeCrc16Modbus(buffer[base..<crcOffset])

        // Some unsolicited 55 00 01 push frames omit CRC validation on older firmwares; require valid CRC on standard 55 60 01 frames.
        let isPush = headerType == headerTypePush
        if !isPush && actualCrc != expectedCrc {
            return (nil, 1)
        }

        let opId = buffer[base + 7]
        let payload: [UInt8] = payloadLen > 0
            ? Array(buffer[(base + headerLength)..<crcOffset])
            : []
        let rawBytes = Array(buffer[base..<(base + fullFrameLen)])

        let frame = NothingFrame(
            headerType: headerType,
            commandId: commandId,
            operationId: opId,
            payload: payload,
            isPushNotification: isPush,
            rawBytes: rawBytes
        )
        return (frame, fullFrameLen)
    }

    public static func tryDecodeFrame(_ buffer: [UInt8]) -> (frame: NothingFrame?, bytesConsumed: Int) {
        tryDecodeFrame(buffer[...])
    }

    // MARK: - Command Builders

    public static func buildReadBatteryFrame(op: UInt8 = 0x01) -> [UInt8] {
        encodeFrame(commandId: cmdReadBattery, payload: [], operationId: op)
    }

    public static func buildReadFirmwareFrame(op: UInt8 = 0x03) -> [UInt8] {
        encodeFrame(commandId: cmdReadFirmware, payload: [], operationId: op)
    }

    public static func buildReadDeviceInfoFrame(op: UInt8 = 0x05) -> [UInt8] {
        encodeFrame(commandId: cmdReadDeviceInfo, payload: [], operationId: op)
    }

    public static func buildReadAncFrame(op: UInt8 = 0x0C) -> [UInt8] {
        encodeFrame(commandId: cmdReadAnc, payload: [0x03], operationId: op)
    }

    public static func buildSetAncFrame(mode: NoiseControlMode, level: AncLevel, op: UInt8 = 0x10) -> [UInt8] {
        let modeByte = encodeAncModeByte(mode: mode, level: level)
        return encodeFrame(commandId: cmdSetAnc, payload: [0x01, modeByte, 0x00], operationId: op)
    }

    public static func buildReadInEarFrame(op: UInt8 = 0x20) -> [UInt8] {
        encodeFrame(commandId: cmdReadInEar, payload: [], operationId: op)
    }

    public static func buildSetInEarFrame(enabled: Bool, op: UInt8 = 0x25) -> [UInt8] {
        encodeFrame(commandId: cmdSetInEar, payload: [0x01, 0x01, enabled ? 0x01 : 0x00], operationId: op)
    }

    public static func buildReadLowLatencyFrame(op: UInt8 = 0x26) -> [UInt8] {
        encodeFrame(commandId: cmdReadLowLatency, payload: [], operationId: op)
    }

    public static func buildSetLowLatencyFrame(enabled: Bool, op: UInt8 = 0x27) -> [UInt8] {
        encodeFrame(commandId: cmdSetLowLatency, payload: [enabled ? 0x01 : 0x02, 0x00], operationId: op)
    }

    public static func buildReadEqSlotFrame(op: UInt8 = 0x30) -> [UInt8] {
        encodeFrame(commandId: cmdReadEqSlot, payload: [], operationId: op)
    }

    public static func buildSetEqSlotFrame(slot: OnboardEqSlot, op: UInt8 = 0x31) -> [UInt8] {
        encodeFrame(commandId: cmdSetEqSlot, payload: [slot.rawValue, 0x00], operationId: op)
    }

    public static func buildReadFlatEqSwitchFrame(op: UInt8 = 0x40) -> [UInt8] {
        encodeFrame(commandId: cmdReadFlatEqSwitch, payload: [], operationId: op)
    }

    // MARK: - Mode Mappers & Response Parsers

    public static func encodeAncModeByte(mode: NoiseControlMode, level: AncLevel) -> UInt8 {
        switch mode {
        case .transparency:
            return ancWireTransparency
        case .off:
            return ancWireOff
        case .anc:
            switch level {
            case .high: return ancWireHigh
            case .mid: return ancWireMid
            case .low: return ancWireLow
            case .adaptive: return ancWireAdaptive
            }
        }
    }

    public static func decodeAncModeByte(_ wireByte: UInt8) -> (mode: NoiseControlMode, level: AncLevel)? {
        switch wireByte {
        case ancWireHigh: return (.anc, .high)
        case ancWireMid: return (.anc, .mid)
        case ancWireLow: return (.anc, .low)
        case ancWireAdaptive: return (.anc, .adaptive)
        case ancWireOff: return (.off, .high)
        case ancWireTransparency: return (.transparency, .high)
        default: return nil
        }
    }

    public static func parseAnc(_ frame: NothingFrame) -> (mode: NoiseControlMode, level: AncLevel)? {
        guard frame.commandId == replyAnc || frame.commandId == pushAnc else {
            return nil
        }
        if frame.payload.count >= 2 {
            return decodeAncModeByte(frame.payload[1])
        }
        if frame.payload.count == 1 {
            return decodeAncModeByte(frame.payload[0])
        }
        return nil
    }

    public static func parseFirmware(_ frame: NothingFrame) -> String? {
        guard frame.commandId == replyFirmware, !frame.payload.isEmpty else {
            return nil
        }
        let raw = String(decoding: frame.payload, as: UTF8.self)
            .trimmingCharacters(in: CharacterSet(charactersIn: "\0 \r\n"))
        return raw.isEmpty ? nil : raw
    }

    public static func parseBattery(_ frame: NothingFrame, hasSeparateBuds: Bool) -> BatteryStatus? {
        guard frame.commandId == replyBattery || frame.commandId == pushBattery else {
            return nil
        }
        let p = frame.payload
        guard !p.isEmpty else { return nil }

        var status = BatteryStatus(hasSeparateBuds: hasSeparateBuds)

        // Compact 1-byte over-ear payload: [rawLevel]
        if !hasSeparateBuds && p.count == 1 {
            let level = Int(p[0] & 0x7F)
            if level <= 100 {
                status.singlePercent = level
                status.isCharging = (p[0] & 0x80) != 0
                status.hasSeparateBuds = false
                return status
            }
            return nil
        }

        // Compact 2-byte over-ear payload: [unitId, rawLevel]
        if !hasSeparateBuds && p.count == 2 {
            let level = Int(p[1] & 0x7F)
            if level <= 100 {
                status.singlePercent = level
                status.isCharging = (p[1] & 0x80) != 0
                status.hasSeparateBuds = false
                return status
            }
            return nil
        }

        let count = Int(p[0])
        let hasCountedPairs = count > 0 && p.count >= 1 + count * 2
        var anyValid = false
        var firstValidFallback: Int?
        var firstFallbackCharging = false

        if hasCountedPairs {
            for i in 0..<count {
                let unitId = p[1 + i * 2]
                let rawVal = p[2 + i * 2]
                let charging = (rawVal & 0x80) != 0
                let level = Int(rawVal & 0x7F)
                if level > 100 { continue }

                if firstValidFallback == nil {
                    firstValidFallback = level
                    firstFallbackCharging = charging
                }

                if !hasSeparateBuds {
                    if unitId == 0x01 || unitId == 0x04 || unitId == 0x05 {
                        status.singlePercent = level
                        if charging { status.isCharging = true }
                        status.hasSeparateBuds = false
                        anyValid = true
                    }
                    continue
                }

                anyValid = true
                if charging { status.isCharging = true }

                switch unitId {
                case 0x01:
                    status.singlePercent = level
                    status.hasSeparateBuds = false
                case 0x02:
                    status.leftPercent = level
                    status.hasSeparateBuds = true
                case 0x03:
                    status.rightPercent = level
                    status.hasSeparateBuds = true
                case 0x04:
                    status.casePercent = level
                    status.hasSeparateBuds = true
                default:
                    break
                }
            }
        }

        if !hasSeparateBuds && !anyValid {
            if let fallback = firstValidFallback {
                status.singlePercent = fallback
                status.isCharging = firstFallbackCharging
                status.hasSeparateBuds = false
                return status
            }

            for i in 1..<p.count {
                let level = Int(p[i] & 0x7F)
                if (1...100).contains(level) {
                    status.singlePercent = level
                    status.isCharging = (p[i] & 0x80) != 0
                    status.hasSeparateBuds = false
                    return status
                }
            }
        }

        return anyValid ? status : nil
    }

    public static func parseLowLatency(_ frame: NothingFrame) -> Bool? {
        guard frame.commandId == replyLowLatency, !frame.payload.isEmpty else {
            return nil
        }
        return frame.payload[0] == 0x01
    }

    public static func parseInEar(_ frame: NothingFrame) -> Bool? {
        guard frame.commandId == replyInEar, !frame.payload.isEmpty else {
            return nil
        }
        return frame.payload.count >= 3 ? frame.payload[2] == 0x01 : frame.payload[0] == 0x01
    }

    public static func parseEqSlot(_ frame: NothingFrame) -> OnboardEqSlot? {
        guard frame.commandId == replyEqSlot, !frame.payload.isEmpty else {
            return nil
        }
        return OnboardEqSlot(rawValue: frame.payload[0])
    }

    /// Ordered initial handshake probe frames used to verify a live device responds
    /// before reporting connected. Includes Flat EQ switch read (0xC060) for Headphone (1) Pro.
    public static func buildHandshakeProbeFrames(modelId: DeviceModelId, nextOp: () -> UInt8) -> [[UInt8]] {
        var frames: [[UInt8]] = [
            buildReadBatteryFrame(op: nextOp()),
            buildReadFirmwareFrame(op: nextOp()),
            buildReadAncFrame(op: nextOp()),
        ]
        if modelId == .headphone1Pro {
            frames.append(buildReadFlatEqSwitchFrame(op: nextOp()))
        }
        return frames
    }

    /// Applies a decoded Nothing protocol reply or push frame to `state`.
    @discardableResult
    public static func applyFrame(_ frame: NothingFrame, to state: inout LiveDeviceState) -> (changed: Bool, summary: String) {
        if let flatLocked = NothingBleProtocol.parsePhysicalFlatEqSwitch(frame) {
            state.physicalFlatEqSwitchLocked = flatLocked
            if flatLocked && state.noiseControl == .transparency {
                state.noiseControl = .off
            }
            return (true, "FlatEqSwitchLocked=\(flatLocked)")
        }

        if let battery = parseBattery(frame, hasSeparateBuds: state.modelId.hasSeparateBuds) {
            state.battery = battery
            return (true, "Battery=\(battery.formatDetail())")
        }

        if let fw = parseFirmware(frame) {
            state.firmwareVersion = fw
            return (true, "Firmware=\(fw)")
        }

        if let anc = parseAnc(frame) {
            state.noiseControl = anc.mode
            if anc.mode == .anc {
                state.ancStrength = anc.level
            }
            let summary = anc.mode == .anc ? "ANC=\(anc.level)" : "NoiseControl=\(anc.mode)"
            return (true, summary)
        }

        if let ll = parseLowLatency(frame) {
            state.lowLatencyEnabled = ll
            return (true, "LowLatency=\(ll)")
        }

        if let inEar = parseInEar(frame) {
            state.inEarDetectionEnabled = inEar
            return (true, "InEarDetection=\(inEar)")
        }

        if let eqSlot = parseEqSlot(frame) {
            state.onboardEq = eqSlot
            return (true, "OnboardEq=\(eqSlot)")
        }

        switch frame.commandId {
        case ackSetAnc:
            return (false, "AckSetAnc(status=\(frame.payload.first.map(String.init) ?? "none"))")
        case ackSetInEar:
            return (false, "AckSetInEar(status=\(frame.payload.first.map(String.init) ?? "none"))")
        case ackSetLowLatency:
            return (false, "AckSetLowLatency(status=\(frame.payload.first.map(String.init) ?? "none"))")
        case ackSetEqSlot:
            return (false, "AckSetEqSlot(status=\(frame.payload.first.map(String.init) ?? "none"))")
        default:
            break
        }

        let cmdHex = String(format: "0x%04X", frame.commandId)
        return (false, "UnhandledCmd=\(cmdHex) (len=\(frame.payload.count), push=\(frame.isPushNotification))")
    }

    public static func hexString(from bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02X", $0) }.joined()
    }

    public static func bytes(fromHex hex: String) -> [UInt8]? {
        let clean = hex.replacingOccurrences(of: " ", with: "")
        guard clean.count % 2 == 0 else { return nil }
        var out: [UInt8] = []
        out.reserveCapacity(clean.count / 2)
        var idx = clean.startIndex
        while idx < clean.endIndex {
            let next = clean.index(idx, offsetBy: 2)
            guard let byte = UInt8(clean[idx..<next], radix: 16) else { return nil }
            out.append(byte)
            idx = next
        }
        return out
    }
}

/// Stateful byte-stream accumulator extracting validated NothingFrames from fragmented RFCOMM / BLE chunks.
public final class NothingFrameStreamParser {
    private var buffer: [UInt8] = []

    public init() {
        buffer.reserveCapacity(256)
    }

    public func feed(_ chunk: [UInt8]) -> [NothingFrame] {
        guard !chunk.isEmpty else { return [] }
        buffer.append(contentsOf: chunk)

        var results: [NothingFrame] = []
        while buffer.count >= NothingProtocol.minFrameLength {
            let decoded = NothingProtocol.tryDecodeFrame(buffer[...])
            if let frame = decoded.frame {
                results.append(frame)
                buffer.removeFirst(decoded.bytesConsumed)
            } else if decoded.bytesConsumed > 0 {
                buffer.removeFirst(decoded.bytesConsumed)
            } else {
                break
            }
        }

        if buffer.count > 4096 {
            buffer.removeAll(keepingCapacity: true)
        }

        return results
    }

    public func reset() {
        buffer.removeAll(keepingCapacity: true)
    }
}
