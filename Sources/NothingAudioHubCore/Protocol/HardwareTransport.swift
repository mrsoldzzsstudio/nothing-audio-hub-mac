import Foundation

public struct BluetoothDiscoverySnapshot: Sendable {
    public let allBluetoothDeviceNames: [String]
    public let supportedDevices: [DiscoveredNothingDevice]

    public init(allBluetoothDeviceNames: [String], supportedDevices: [DiscoveredNothingDevice]) {
        self.allBluetoothDeviceNames = allBluetoothDeviceNames
        self.supportedDevices = supportedDevices
    }
}

public protocol NothingTransport: AnyObject {
    var transportType: ConnectionTransport { get }
    var isConnected: Bool { get }
    var currentState: LiveDeviceState { get }
    var onStateUpdated: ((LiveDeviceState) -> Void)? { get set }
    var onDiagnosticLog: ((String) -> Void)? { get set }

    func connect(to device: DiscoveredNothingDevice) async -> Bool
    func disconnect() async
    func refreshTelemetry() async
    func setNoiseControl(mode: NoiseControlMode, level: AncLevel) async -> Bool
    func setLowLatency(enabled: Bool) async -> Bool
    func setInEarDetection(enabled: Bool) async -> Bool
    func setOnboardEqSlot(_ slot: OnboardEqSlot) async -> Bool
}
