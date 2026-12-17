import Foundation
import Testing
@testable import NothingAudioHubCore

@Suite("Nothing Protocol")
struct NothingProtocolTests {

    @Test("Golden hardware packets pass CRC-16/MODBUS and decode")
    func goldenHardwarePacketsPassCrcAndDecode() throws {
        let packets = [
            "5560010FF00300CB010700C5AF", // ANC Transparency
            "5560010FF00300CD010500C447", // ANC Off
            "55600104F0030025010100B294", // In-Ear Detection Off
            "55600104F00300260101017310", // In-Ear Detection On
            "55600140F00200280200A704",   // Low Latency Off
            "55600140F0020027010097F7",   // Low Latency On
            "55600142C0000003E0D1",       // Read Firmware Request
            "55600106C000000590DC",       // Read Device Info Request
            "5560011EC001000C039819",     // Read ANC Request
            "5560011E4006000C010700020400107A", // Read ANC Reply (Transparency)
        ]

        for hex in packets {
            let raw = try #require(NothingProtocol.bytes(fromHex: hex))
            let (frame, consumed) = NothingProtocol.tryDecodeFrame(raw)
            #expect(frame != nil, "Failed to decode golden packet: \(hex)")
            #expect(consumed == raw.count, "Consumed mismatch on: \(hex)")
        }
    }

    @Test("Command builders produce exact golden wire bytes")
    func commandBuildersMatchExactGoldenBytes() {
        #expect(
            NothingProtocol.bytes(fromHex: "5560010FF00300CB010700C5AF")
                == NothingProtocol.buildSetAncFrame(mode: .transparency, level: .high, op: 0xCB)
        )
        #expect(
            NothingProtocol.bytes(fromHex: "5560010FF00300CD010500C447")
                == NothingProtocol.buildSetAncFrame(mode: .off, level: .high, op: 0xCD)
        )
        #expect(
            NothingProtocol.bytes(fromHex: "55600104F00300260101017310")
                == NothingProtocol.buildSetInEarFrame(enabled: true, op: 0x26)
        )
        #expect(
            NothingProtocol.bytes(fromHex: "55600140F0020027010097F7")
                == NothingProtocol.buildSetLowLatencyFrame(enabled: true, op: 0x27)
        )
        #expect(
            NothingProtocol.bytes(fromHex: "55600142C0000003E0D1")
                == NothingProtocol.buildReadFirmwareFrame(op: 0x03)
        )
        #expect(
            NothingProtocol.bytes(fromHex: "5560011EC001000C039819")
                == NothingProtocol.buildReadAncFrame(op: 0x0C)
        )
    }

    @Test("Battery, firmware, ANC, and EQ decoders parse telemetry accurately")
    func telemetryDecoders() throws {
        // Ear (3) L=88% (charging), R=84%, Case=65%
        let battEar3 = NothingProtocol.encodeFrame(
            commandId: NothingProtocol.replyBattery,
            payload: [0x03, 0x02, 0x80 | 88, 0x03, 84, 0x04, 65],
            operationId: 0x09
        )
        let ear3Frame = try #require(NothingProtocol.tryDecodeFrame(battEar3).frame)
        let ear3Status = try #require(NothingProtocol.parseBattery(ear3Frame, hasSeparateBuds: true))
        #expect(ear3Status.hasSeparateBuds == true)
        #expect(ear3Status.isCharging == true)
        #expect(ear3Status.leftPercent == 88)
        #expect(ear3Status.rightPercent == 84)
        #expect(ear3Status.casePercent == 65)
        #expect(ear3Status.headlinePercent == 84)

        // Headphone (1) single battery = 93%
        let battHp1 = NothingProtocol.encodeFrame(
            commandId: NothingProtocol.replyBattery,
            payload: [0x01, 0x01, 93],
            operationId: 0x0A
        )
        let hp1Frame = try #require(NothingProtocol.tryDecodeFrame(battHp1).frame)
        let hp1Status = try #require(NothingProtocol.parseBattery(hp1Frame, hasSeparateBuds: false))
        #expect(hp1Status.hasSeparateBuds == false)
        #expect(hp1Status.singlePercent == 93)
        #expect(hp1Status.formatHeadline() == "93%")

        // Firmware reply ("1.0.1.101")
        let fwRaw = try #require(NothingProtocol.bytes(fromHex: "5560014240090003312E302E312E313031FA36"))
        let fwFrame = try #require(NothingProtocol.tryDecodeFrame(fwRaw).frame)
        #expect(NothingProtocol.parseFirmware(fwFrame) == "1.0.1.101")

        // ANC reply (Transparency)
        let ancRaw = try #require(NothingProtocol.bytes(fromHex: "5560011E4006000C010700020400107A"))
        let ancFrame = try #require(NothingProtocol.tryDecodeFrame(ancRaw).frame)
        let anc = try #require(NothingProtocol.parseAnc(ancFrame))
        #expect(anc.mode == .transparency)

        // Onboard EQ slot reply
        let eqRaw = NothingProtocol.encodeFrame(
            commandId: NothingProtocol.replyEqSlot,
            payload: [OnboardEqSlot.advanced.rawValue],
            operationId: 0x31
        )
        let eqFrame = try #require(NothingProtocol.tryDecodeFrame(eqRaw).frame)
        #expect(NothingProtocol.parseEqSlot(eqFrame) == .advanced)
    }

    @Test("Over-ear battery parser handles all unit IDs and compact payloads")
    func singleBatteryOverEarVariants() throws {
        let cases: [([UInt8], Int, Bool)] = [
            ([0x01, 0x01, 78], 78, false),
            ([0x01, 0x04, 0x80 | 64], 64, true),
            ([0x01, 0x05, 91], 91, false),
            ([0x01, 0x09, 55], 55, false),
            ([0x04, 82], 82, false),
            ([0x80 | 45], 45, true),
        ]

        for (payload, expectedPct, expectedCharging) in cases {
            let wire = NothingProtocol.encodeFrame(
                commandId: NothingProtocol.replyBattery,
                payload: payload,
                operationId: 0x0B
            )
            let frame = try #require(NothingProtocol.tryDecodeFrame(wire).frame)
            let status = try #require(NothingProtocol.parseBattery(frame, hasSeparateBuds: false))
            #expect(status.hasSeparateBuds == false)
            #expect(status.singlePercent == expectedPct)
            #expect(status.isCharging == expectedCharging)
            #expect(status.formatHeadline() == "\(expectedPct)%")
        }
    }

    @Test("Stream parser handles noise, fragmentation, and back-to-back frames")
    func streamParserFragmentation() {
        let f1 = NothingProtocol.buildSetAncFrame(mode: .anc, level: .adaptive, op: 0x11)
        let f2 = NothingProtocol.buildSetLowLatencyFrame(enabled: true, op: 0x12)

        var stream: [UInt8] = [0x00, 0xFF, 0x42]
        stream.append(contentsOf: f1)
        stream.append(0x13)
        stream.append(contentsOf: f2)

        let parser = NothingFrameStreamParser()
        var decoded: [NothingFrame] = []

        var i = 0
        while i < stream.count {
            let end = min(i + 3, stream.count)
            decoded.append(contentsOf: parser.feed(Array(stream[i..<end])))
            i = end
        }

        #expect(decoded.count == 2)
        #expect(decoded[0].commandId == NothingProtocol.cmdSetAnc)
        #expect(decoded[1].commandId == NothingProtocol.cmdSetLowLatency)
    }

    @Test("BLE protocol chunks frames and detects Flat EQ switch lock")
    func bleChunkingAndFlatEqSwitch() {
        let lockFrame = NothingBleProtocol.buildFlatEqSwitchNotification(locked: true, op: 0x44)
        let chunks = NothingBleProtocol.chunkForBleWrite(lockFrame, maxPayloadBytes: 5)
        #expect(chunks.count >= 3)

        let parser = NothingFrameStreamParser()
        var frames: [NothingFrame] = []
        for chunk in chunks {
            frames.append(contentsOf: parser.feed(chunk))
        }
        #expect(frames.count == 1)
        #expect(NothingBleProtocol.parsePhysicalFlatEqSwitch(frames[0]) == true)
    }

    @Test("ConnectionGuard matches only three flagship models and classifies notices")
    func connectionGuardMatchingAndNotices() {
        #expect(ConnectionGuard.matchSupportedModel("Nothing Headphone (1) Pro") == .headphone1Pro)
        #expect(ConnectionGuard.matchSupportedModel("Nothing Headphone (1)") == .headphone1)
        #expect(ConnectionGuard.matchSupportedModel("Nothing Ear (3)") == .ear3)
        #expect(ConnectionGuard.matchSupportedModel("CMF Buds Pro 2") == nil)
        #expect(ConnectionGuard.matchSupportedModel("Sony WH-1000XM5") == nil)

        #expect(!ConnectionGuard.isRealBusyControlChannel(
            isDeviceBluetoothConnected: false,
            isUsbCAudioActive: false,
            ioReturn: ConnectionGuard.ioReturnBusy
        ))
        #expect(ConnectionGuard.isRealBusyControlChannel(
            isDeviceBluetoothConnected: true,
            isUsbCAudioActive: false,
            ioReturn: ConnectionGuard.ioReturnExclusiveAccess
        ))

        let offlineHp1 = LiveDeviceState(modelId: .headphone1, transport: .preview, isHardwareConnected: false)
        #expect(ConnectionGuard.evaluateNotice(offlineHp1).message == "Headphone not connected")
        #expect(offlineHp1.battery.formatHeadline() == "-")

        let offlineEar3 = LiveDeviceState(modelId: .ear3, transport: .preview, isHardwareConnected: false)
        #expect(ConnectionGuard.evaluateNotice(offlineEar3).message == "Earbuds not connected")

        let offlinePro = LiveDeviceState(modelId: .headphone1Pro, transport: .preview, isHardwareConnected: false)
        let proNotice = ConnectionGuard.evaluateNotice(offlinePro)
        #expect(proNotice.message.contains("beta"))
        #expect(proNotice.message.contains("Headphone not connected"))

        let busyHp1 = LiveDeviceState(modelId: .headphone1, controlChannelBusy: true)
        #expect(ConnectionGuard.evaluateNotice(busyHp1).message.contains("Close Nothing X on your phone"))

        let lockedPro = LiveDeviceState(
            modelId: .headphone1Pro,
            transport: .bluetoothRfcomm,
            isHardwareConnected: true,
            physicalFlatEqSwitchLocked: true
        )
        #expect(ConnectionGuard.evaluateNotice(lockedPro).code == "FLAT_EQ_LOCK")
        #expect(ConnectionGuard.isControlLockedByFlatEqSwitch(lockedPro, requestedMode: .transparency))
        #expect(!ConnectionGuard.isControlLockedByFlatEqSwitch(lockedPro, requestedMode: .anc))
    }
}
