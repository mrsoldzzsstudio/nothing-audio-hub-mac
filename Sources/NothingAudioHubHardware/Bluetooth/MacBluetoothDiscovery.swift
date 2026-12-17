import Foundation
import IOBluetooth
import NothingAudioHubCore

public enum MacBluetoothDiscovery {
    /// Enumerates paired Bluetooth devices via IOBluetooth and classifies supported flagship Nothing models.
    /// Device MAC addresses are kept only in memory for transport connection and never logged.
    public static func discoverDevices() -> BluetoothDiscoverySnapshot {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return BluetoothDiscoverySnapshot(allBluetoothDeviceNames: [], supportedDevices: [])
        }

        var allNames: [String] = []
        var supported: [DiscoveredNothingDevice] = []

        for device in paired {
            let name = (device.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !name.isEmpty {
                allNames.append(name)
            }
            guard let model = ConnectionGuard.matchSupportedModel(name) else {
                continue
            }
            let addr = device.addressString ?? ""
            supported.append(
                DiscoveredNothingDevice(
                    modelId: model,
                    name: name,
                    address: addr,
                    isConnected: device.isConnected(),
                    isBleCapable: model == .headphone1Pro,
                    isUsbCAudioActive: false
                )
            )
        }

        return BluetoothDiscoverySnapshot(
            allBluetoothDeviceNames: allNames,
            supportedDevices: supported
        )
    }

    /// Finds the underlying `IOBluetoothDevice` matching a discovered device (by address first, then model).
    public static func findPairedDevice(for target: DiscoveredNothingDevice) -> IOBluetoothDevice? {
        guard let paired = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else {
            return nil
        }

        if !target.address.isEmpty {
            let normalizedTarget = target.address.lowercased().replacingOccurrences(of: "-", with: ":")
            if let exact = paired.first(where: {
                ($0.addressString ?? "").lowercased().replacingOccurrences(of: "-", with: ":") == normalizedTarget
            }) {
                return exact
            }
        }

        return paired.first(where: { ConnectionGuard.matchSupportedModel($0.name) == target.modelId })
    }

    /// Returns a human-readable summary of all cached SDP services on the device (names + RFCOMM channels, no MACs).
    public static func summarizeSdpServices(on device: IOBluetoothDevice) -> [(serviceName: String, rfcommChannel: UInt8?)] {
        guard let services = device.services as? [IOBluetoothSDPServiceRecord] else {
            return []
        }
        return services.map { record in
            let name = record.getServiceName() ?? "<unnamed>"
            var ch: BluetoothRFCOMMChannelID = 0
            let status = record.getRFCOMMChannelID(&ch)
            return (name, status == kIOReturnSuccess ? ch : nil)
        }
    }
}
