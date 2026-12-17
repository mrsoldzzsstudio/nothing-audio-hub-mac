import Foundation

public enum AcousticRepositoryError: Error, LocalizedError {
    case resourceNotFound
    case invalidDeviceCount(Int)

    public var errorDescription: String? {
        switch self {
        case .resourceNotFound:
            return "Bundled acoustic_profiles.json resource was not found."
        case .invalidDeviceCount(let count):
            return "Expected exactly 3 supported flagship Nothing models, found \(count)."
        }
    }
}

/// Loads the SoundGuys B&K 5128 acoustic profiles database and persists user-created 8-band PEQ presets locally.
public final class AcousticProfileRepository {
    public let userPresetsFileURL: URL

    public init(userPresetsFileURL: URL? = nil) {
        if let customURL = userPresetsFileURL {
            self.userPresetsFileURL = customURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSTemporaryDirectory())
            self.userPresetsFileURL = appSupport
                .appendingPathComponent("MRSOLDZ.STUDIO", isDirectory: true)
                .appendingPathComponent("NothingAudioHub", isDirectory: true)
                .appendingPathComponent("user_presets.json", isDirectory: false)
        }
    }

    public func loadDatabase(explicitURL: URL? = nil) throws -> AcousticDatabase {
        let url: URL
        if let explicitURL, FileManager.default.fileExists(atPath: explicitURL.path) {
            url = explicitURL
        } else if let directMainRes = Bundle.main.url(forResource: "acoustic_profiles", withExtension: "json") {
            url = directMainRes
        } else if let nestedBundleURL = Bundle.main.resourceURL?.appendingPathComponent("NothingAudioHub_NothingAudioHubCore.bundle"),
                  let nestedBundle = Bundle(url: nestedBundleURL),
                  let nestedJSON = nestedBundle.url(forResource: "acoustic_profiles", withExtension: "json")
        {
            url = nestedJSON
        } else if let bundledURL = Bundle.module.url(forResource: "acoustic_profiles", withExtension: "json") {
            url = bundledURL
        } else {
            throw AcousticRepositoryError.resourceNotFound
        }

        let data = try Data(contentsOf: url)
        let decoder = JSONDecoder()
        let db = try decoder.decode(AcousticDatabase.self, from: data)
        guard db.devices.count == 3 else {
            throw AcousticRepositoryError.invalidDeviceCount(db.devices.count)
        }
        return db
    }

    public func loadUserPresets() -> [UserPresetRecord] {
        guard FileManager.default.fileExists(atPath: userPresetsFileURL.path) else {
            return []
        }
        do {
            let data = try Data(contentsOf: userPresetsFileURL)
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            return try decoder.decode([UserPresetRecord].self, from: data)
        } catch {
            return []
        }
    }

    public func saveUserPreset(_ record: UserPresetRecord) throws {
        var all = loadUserPresets()
        if let idx = all.firstIndex(where: {
            $0.id.caseInsensitiveCompare(record.id) == .orderedSame
                || ($0.deviceId.caseInsensitiveCompare(record.deviceId) == .orderedSame
                    && $0.name.caseInsensitiveCompare(record.name) == .orderedSame)
        }) {
            all[idx] = record
        } else {
            all.append(record)
        }
        try persistUserPresets(all)
    }

    @discardableResult
    public func deleteUserPreset(id: String) throws -> Bool {
        var all = loadUserPresets()
        let before = all.count
        all.removeAll { $0.id.caseInsensitiveCompare(id) == .orderedSame }
        if all.count != before {
            try persistUserPresets(all)
            return true
        }
        return false
    }

    private func persistUserPresets(_ presets: [UserPresetRecord]) throws {
        let dir = userPresetsFileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(presets)
        try data.write(to: userPresetsFileURL, options: .atomic)
    }
}
