import Foundation

public enum DeviceModelId: String, Codable, CaseIterable, Hashable, Sendable {
    case headphone1Pro = "headphone-1-pro"
    case headphone1 = "headphone-1"
    case ear3 = "ear-3"

    public var displayName: String {
        switch self {
        case .headphone1Pro: return "Nothing Headphone (1) Pro"
        case .headphone1: return "Nothing Headphone (1)"
        case .ear3: return "Nothing Ear (3)"
        }
    }

    public var hasSeparateBuds: Bool {
        self == .ear3
    }
}

public enum PeqFilterType: String, Codable, CaseIterable, Hashable, Sendable {
    case PK
    case LS
    case HS
}

public struct AcousticPoint: Codable, Equatable, Hashable, Sendable {
    public let hz: Double
    public let db: Double

    public init(hz: Double, db: Double) {
        self.hz = hz
        self.db = db
    }
}

public struct PeqBand: Codable, Equatable, Hashable, Sendable {
    public var filterType: PeqFilterType
    public var frequencyHz: Double
    public var gainDb: Double
    public var q: Double

    public init(
        filterType: PeqFilterType = .PK,
        frequencyHz: Double = 1000.0,
        gainDb: Double = 0.0,
        q: Double = 1.0
    ) {
        self.filterType = filterType
        self.frequencyHz = frequencyHz
        self.gainDb = gainDb
        self.q = q
    }
}

public struct EqPreset: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let index: Int
    public let code: String
    public let name: String
    public let acousticDescription: String
    public let preampDb: Double
    public let bands: [PeqBand]

    public var displayTitle: String {
        "\(code) \(name)"
    }

    public init(
        id: String,
        index: Int,
        code: String,
        name: String,
        acousticDescription: String,
        preampDb: Double,
        bands: [PeqBand]
    ) {
        self.id = id
        self.index = index
        self.code = code
        self.name = name
        self.acousticDescription = acousticDescription
        self.preampDb = preampDb
        self.bands = bands
    }
}

public struct DeviceProfile: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let name: String
    public let shortName: String
    public let formFactor: String
    public let driverSpec: String
    public let bluetoothVersion: String
    public let controlChannel: String
    public let wiredSupport: String
    public let batteryRating: String
    public let hasPhysicalFlatEqSwitch: Bool
    public let hasCaseBattery: Bool
    public let usbCDisablesBluetoothControl: Bool
    public let bluetoothNamePatterns: [String]
    public let soundGuysScore: Double
    public let mdaqsScore: Double
    public let ancScore: Double
    public let stockSummary: String
    public let stockFrequencyResponse: [AcousticPoint]
    public let presets: [EqPreset]

    public var modelId: DeviceModelId {
        guard let model = DeviceModelId(rawValue: id) else {
            preconditionFailure("Unsupported device id: \(id)")
        }
        return model
    }
}

public struct AcousticDatabase: Codable, Equatable, Sendable {
    public let schemaVersion: String
    public let project: String
    public let author: String
    public let measurementSource: String
    public let disclaimer: String
    public let referenceTarget: [AcousticPoint]
    public let devices: [DeviceProfile]

    public func device(for modelId: DeviceModelId) -> DeviceProfile? {
        devices.first { $0.id == modelId.rawValue }
    }
}

public struct UserPresetRecord: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var deviceId: String
    public var name: String
    public var savedAtUtc: Date
    public var bands: [PeqBand]

    public init(
        id: String = String(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)).lowercased(),
        deviceId: String,
        name: String = "USER CUSTOM",
        savedAtUtc: Date = Date(),
        bands: [PeqBand]
    ) {
        self.id = id
        self.deviceId = deviceId
        self.name = name
        self.savedAtUtc = savedAtUtc
        self.bands = bands
    }
}
