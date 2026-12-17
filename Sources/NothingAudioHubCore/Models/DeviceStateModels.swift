import Foundation

public enum NoiseControlMode: String, Codable, CaseIterable, Hashable, Sendable {
    case anc
    case transparency
    case off
}

public enum AncLevel: String, Codable, CaseIterable, Hashable, Sendable {
    case high
    case mid
    case low
    case adaptive
}

public enum ConnectionTransport: String, Codable, CaseIterable, Hashable, Sendable {
    case preview
    case bluetoothRfcomm
    case bluetoothBle
    case usbCDspOnly
}

public enum OnboardEqSlot: UInt8, Codable, CaseIterable, Hashable, Sendable {
    case balanced = 0x00
    case voice = 0x01
    case moreTreble = 0x02
    case moreBass = 0x03
    case custom = 0x05
    case advanced = 0x06
}

public enum NoticeSeverity: String, Codable, Hashable, Sendable {
    case none
    case info
    case warning
}

public struct DeviceConnectionNotice: Equatable, Sendable {
    public let severity: NoticeSeverity
    public let code: String
    public let title: String
    public let message: String

    public static let empty = DeviceConnectionNotice(severity: .none, code: "", title: "", message: "")

    public var isVisible: Bool {
        severity != .none && !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public init(severity: NoticeSeverity, code: String, title: String, message: String) {
        self.severity = severity
        self.code = code
        self.title = title
        self.message = message
    }
}

public struct BatteryStatus: Equatable, Sendable {
    public var singlePercent: Int?
    public var leftPercent: Int?
    public var rightPercent: Int?
    public var casePercent: Int?
    public var isCharging: Bool
    public var hasSeparateBuds: Bool

    public init(
        singlePercent: Int? = nil,
        leftPercent: Int? = nil,
        rightPercent: Int? = nil,
        casePercent: Int? = nil,
        isCharging: Bool = false,
        hasSeparateBuds: Bool = false
    ) {
        self.singlePercent = singlePercent
        self.leftPercent = leftPercent
        self.rightPercent = rightPercent
        self.casePercent = casePercent
        self.isCharging = isCharging
        self.hasSeparateBuds = hasSeparateBuds
    }

    public var headlinePercent: Int? {
        if !hasSeparateBuds {
            return singlePercent
        }
        if let left = leftPercent, let right = rightPercent {
            return min(left, right)
        }
        return leftPercent ?? rightPercent ?? casePercent
    }

    public func formatHeadline() -> String {
        if let pct = headlinePercent {
            return "\(pct)%"
        }
        return "-"
    }

    public func formatDetail() -> String {
        if !hasSeparateBuds {
            guard let pct = singlePercent else { return "-" }
            return isCharging ? "\(pct)% CHG" : "\(pct)%"
        }

        var parts: [String] = []
        if let left = leftPercent { parts.append("L \(left)%") }
        if let right = rightPercent { parts.append("R \(right)%") }
        if let casePct = casePercent { parts.append("CASE \(casePct)%") }
        return parts.isEmpty ? "-" : parts.joined(separator: " · ")
    }
}

public struct DiscoveredNothingDevice: Equatable, Sendable {
    public let modelId: DeviceModelId
    public let name: String
    /// Internal opaque hardware identifier (never logged).
    public let address: String
    public let isConnected: Bool
    public let isBleCapable: Bool
    public let isUsbCAudioActive: Bool

    public init(
        modelId: DeviceModelId,
        name: String,
        address: String,
        isConnected: Bool,
        isBleCapable: Bool = false,
        isUsbCAudioActive: Bool = false
    ) {
        self.modelId = modelId
        self.name = name
        self.address = address
        self.isConnected = isConnected
        self.isBleCapable = isBleCapable
        self.isUsbCAudioActive = isUsbCAudioActive
    }
}

public struct LiveDeviceState: Equatable, Sendable {
    public var modelId: DeviceModelId
    public var transport: ConnectionTransport
    public var isHardwareConnected: Bool
    public var deviceName: String
    public var firmwareVersion: String
    public var serialNumber: String
    public var battery: BatteryStatus
    public var noiseControl: NoiseControlMode
    public var ancStrength: AncLevel
    public var lowLatencyEnabled: Bool
    public var inEarDetectionEnabled: Bool
    public var onboardEq: OnboardEqSlot
    public var physicalFlatEqSwitchLocked: Bool
    public var usbCAudioActive: Bool
    public var controlChannelBusy: Bool

    public init(
        modelId: DeviceModelId = .headphone1,
        transport: ConnectionTransport = .preview,
        isHardwareConnected: Bool = false,
        deviceName: String = "",
        firmwareVersion: String = "-",
        serialNumber: String = "",
        battery: BatteryStatus = BatteryStatus(),
        noiseControl: NoiseControlMode = .anc,
        ancStrength: AncLevel = .high,
        lowLatencyEnabled: Bool = false,
        inEarDetectionEnabled: Bool = true,
        onboardEq: OnboardEqSlot = .balanced,
        physicalFlatEqSwitchLocked: Bool = false,
        usbCAudioActive: Bool = false,
        controlChannelBusy: Bool = false
    ) {
        self.modelId = modelId
        self.transport = transport
        self.isHardwareConnected = isHardwareConnected
        self.deviceName = deviceName
        self.firmwareVersion = firmwareVersion
        self.serialNumber = serialNumber
        self.battery = battery
        self.noiseControl = noiseControl
        self.ancStrength = ancStrength
        self.lowLatencyEnabled = lowLatencyEnabled
        self.inEarDetectionEnabled = inEarDetectionEnabled
        self.onboardEq = onboardEq
        self.physicalFlatEqSwitchLocked = physicalFlatEqSwitchLocked
        self.usbCAudioActive = usbCAudioActive
        self.controlChannelBusy = controlChannelBusy
    }
}
