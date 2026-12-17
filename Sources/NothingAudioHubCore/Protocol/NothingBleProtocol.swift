import Foundation

/// BLE GATT protocol constants, ATT MTU packet chunking, and hardware Flat EQ switch
/// state parsing for Nothing Headphone (1) Pro.
public enum NothingBleProtocol {
    public static let batteryServiceUuidString = "0000180f-0000-1000-8000-00805f9b34fb"
    public static let batteryLevelCharUuidString = "00002a19-0000-1000-8000-00805f9b34fb"
    public static let deviceInfoServiceUuidString = "0000180a-0000-1000-8000-00805f9b34fb"
    public static let firmwareRevisionCharUuidString = "00002a26-0000-1000-8000-00805f9b34fb"

    public static let controlServiceUuidString = "aeac4a03-dff5-498f-843a-34487cf133eb"
    public static let controlWriteCharUuidString = "aeac4a04-dff5-498f-843a-34487cf133eb"
    public static let controlNotifyCharUuidString = "aeac4a05-dff5-498f-843a-34487cf133eb"
    public static let altControlServiceUuidString = "0000fe2c-0000-1000-8000-00805f9b34fb"

    public static let defaultBleAttPayloadSize = 20
    public static let negotiatedBleAttPayloadSize = 244

    public static func chunkForBleWrite(_ frame: [UInt8], maxPayloadBytes: Int = defaultBleAttPayloadSize) -> [[UInt8]] {
        precondition(maxPayloadBytes >= 1, "BLE chunk size must be >= 1 byte.")
        guard !frame.isEmpty else { return [] }

        var chunks: [[UInt8]] = []
        var offset = 0
        while offset < frame.count {
            let len = min(maxPayloadBytes, frame.count - offset)
            chunks.append(Array(frame[offset..<(offset + len)]))
            offset += len
        }
        return chunks
    }

    public static func parsePhysicalFlatEqSwitch(_ frame: NothingFrame) -> Bool? {
        guard frame.commandId == NothingProtocol.replyFlatEqSwitch
            || frame.commandId == NothingProtocol.pushFlatEqSwitch
        else {
            return nil
        }
        guard !frame.payload.isEmpty else { return nil }
        return frame.payload[0] == 0x01
    }

    public static func buildFlatEqSwitchNotification(locked: Bool, op: UInt8 = 0x40) -> [UInt8] {
        NothingProtocol.encodeFrame(
            commandId: NothingProtocol.replyFlatEqSwitch,
            payload: [locked ? 0x01 : 0x00],
            operationId: op,
            isPush: false
        )
    }
}
